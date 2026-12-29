// Talks to the database: sign-in, entries, receipts and family invites. index.html draws everything.
window.cloud = (() => {
  const { url, key } = window.COFFER || {};
  if (!url || !key) return null;
  const sb = supabase.createClient(url, key, { auth: { storageKey: 'coffer-auth', detectSessionInUrl: false } });
  const ok = r => { if (r.error) throw r.error; return r.data; };
  const denied = () => Object.assign(Error('denied'), { code: 'denied' });
  let me = null, members = [], others = [], listener = null, chan = null, timer = null, run = 0;

  async function all() {
    const out = [];
    for (let i = 0; ; i += 1000) {
      const d = ok(await sb.from('entries').select('id,member_id,data').order('id').range(i, i + 999));
      out.push(...d.map(r => ({ ...r.data, id: r.id, by: r.member_id })));
      if (d.length < 1000) return out;
    }
  }
  async function refresh() {
    const k = ++run;
    try {
      const [m, rows] = [ok(await sb.from('members').select('id,name,role,active,user_id,created_at,admin').order('created_at')), await all()];
      if (k !== run || !listener) return;
      members = m; me = m.find(x => x.id === me?.id) || null;
      if (!me || !me.active) return listener.gone();
      others = me.admin ? ok(await sb.rpc('other_users')) : [];
      if (k !== run || !listener) return;
      listener.data(rows);
    } catch (e) { if (k === run) listener?.error(e); }
  }
  const soon = () => { clearTimeout(timer); timer = setTimeout(refresh, 250); };
  addEventListener('focus', () => listener && soon());
  addEventListener('online', () => listener && soon());
  document.addEventListener('visibilitychange', () => !document.hidden && listener && soon());

  return {
    get me() { return me; }, get members() { return members; }, get others() { return others; },
    owner: () => me?.role === 'owner', can: r => !!me && (r.by === me.id || me.role === 'owner'),
    async resume() {                       // signed in on this device already?
      const { data } = await sb.auth.getSession();
      if (!data.session) return false;
      const id = ok(await sb.rpc('my_member'));
      if (!id) { await sb.auth.signOut({ scope: 'local' }); return false; }
      me = { id }; return true;
    },
    signIn: async (email, password) => ok(await sb.auth.signInWithPassword({ email, password })),
    invited: async code => ok(await sb.rpc('check_invite', { code })),
    async signUp(email, password, invite) {
      const d = ok(await sb.auth.signUp({ email, password, options: { data: { invite } } }));
      if (!d.session) throw Object.assign(Error('confirm'), { code: 'confirm' });
    },
    async signOut() { this.stop(); await sb.auth.signOut({ scope: 'local' }); me = null; members = []; others = []; },
    password: async password => ok(await sb.auth.updateUser({ password })),
    watch(l) {
      this.stop(); listener = l; refresh();
      chan = sb.channel('entries').on('postgres_changes', { event: '*', schema: 'public', table: 'entries' }, soon).subscribe();
    },
    stop() { listener = null; run++; if (chan) sb.removeChannel(chan); chan = null; },
    async add(id, data, by) { ok(await sb.from('entries').insert({ id, member_id: by || me.id, data })); soon(); },
    async change(id, data) { if (!ok(await sb.from('entries').update({ data }).eq('id', id).select('id')).length) throw denied(); soon(); },
    async remove(id) { if (!ok(await sb.from('entries').delete().eq('id', id).select('id')).length) throw denied(); soon(); },
    async upload(blob) {
      const ext = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'application/pdf': 'pdf' }[blob.type];
      if (!ext) throw Error('only photos and PDFs can be attached');
      const id = `${me.id}/${crypto.randomUUID()}.${ext}`;
      ok(await sb.storage.from('receipts').upload(id, blob, { contentType: blob.type }));
      return { id, contentType: blob.type };
    },
    drop: async ids => ids.length && ok(await sb.storage.from('receipts').remove(ids)),
    links: async ids => ids.length ? ok(await sb.storage.from('receipts').createSignedUrls(ids, 3600)).map(x => x.signedUrl || '') : [],
    invite: async (name, kind) => { const c = ok(await sb.rpc('invite_member', { member_name: name, kind })); soon(); return c; },
    reset: async id => { const c = ok(await sb.rpc('reset_member', { member: id })); soon(); return c; },
    kick: async id => { ok(await sb.rpc('remove_member', { member: id })); soon(); },
  };
})();

// Saves a report: through the Android app when running inside it, as a normal download everywhere else.
window.saveFile = async (name, data) => {
  const type = name.endsWith('.pdf') ? 'application/pdf' : 'text/csv', blob = data instanceof Blob ? data : new Blob([data], { type });
  if (window.CofferAndroid) {
    const b64 = await new Promise((y, n) => { const r = new FileReader(); r.onload = () => y(r.result.split(',')[1]); r.onerror = n; r.readAsDataURL(blob); });
    if (!window.CofferAndroid.save(name, type, b64)) throw Error('save');
    return;
  }
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = name; document.body.append(a); a.click(); a.remove(); setTimeout(() => URL.revokeObjectURL(a.href), 60000);
};
