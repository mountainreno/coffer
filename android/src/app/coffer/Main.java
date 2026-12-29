package app.coffer;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ContentValues;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.os.Environment;
import android.provider.MediaStore;
import android.util.Base64;
import android.webkit.*;
import java.io.OutputStream;

/** Shows the Coffer website full screen, with photo picking and report saving. */
public class Main extends Activity {
  static final String HOME = "https://mountainreno.github.io/coffer/";
  static final int PICK = 1;
  WebView web;
  ValueCallback<Uri[]> picking;

  static boolean ours(Uri u) { return "https".equals(u.getScheme()) && "mountainreno.github.io".equals(u.getHost()) && u.getPath() != null && u.getPath().startsWith("/coffer/"); }

  @Override protected void onCreate(Bundle state) {
    super.onCreate(state);
    web = new WebView(this);
    setContentView(web);
    WebSettings s = web.getSettings();
    s.setJavaScriptEnabled(true);
    s.setDomStorageEnabled(true);
    s.setAllowFileAccess(false);
    s.setAllowContentAccess(false);
    web.addJavascriptInterface(this, "CofferAndroid");
    web.setWebViewClient(new WebViewClient() {
      @Override public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest r) {
        if (ours(r.getUrl())) return false;
        if ("sms".equals(r.getUrl().getScheme())) try { startActivity(new Intent(Intent.ACTION_SENDTO, r.getUrl())); } catch (ActivityNotFoundException e) { }
        else if ("https".equals(r.getUrl().getScheme())) try { startActivity(new Intent(Intent.ACTION_VIEW, r.getUrl())); } catch (ActivityNotFoundException e) { }
        return true;
      }
    });
    web.setWebChromeClient(new WebChromeClient() {
      @Override public boolean onShowFileChooser(WebView v, ValueCallback<Uri[]> done, FileChooserParams p) {
        if (picking != null) picking.onReceiveValue(null);
        picking = done;
        Intent i = new Intent(Intent.ACTION_GET_CONTENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
        i.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, p.getMode() == FileChooserParams.MODE_OPEN_MULTIPLE);
        boolean photos = false;
        for (String t : p.getAcceptTypes()) if (t.startsWith("image/")) photos = true;
        if (photos) i.putExtra(Intent.EXTRA_MIME_TYPES, new String[] {"image/jpeg", "image/png", "image/webp", "application/pdf"});
        try { startActivityForResult(i, PICK); } catch (ActivityNotFoundException e) { picking = null; return false; }
        return true;
      }
    });
    if (state == null || web.restoreState(state) == null) web.loadUrl(HOME);
  }

  @Override protected void onSaveInstanceState(Bundle b) { super.onSaveInstanceState(b); web.saveState(b); }

  @Override protected void onActivityResult(int code, int result, Intent d) {
    if (code != PICK || picking == null) return;
    Uri[] out = null;
    if (result == RESULT_OK && d != null) {
      if (d.getClipData() != null) {
        out = new Uri[d.getClipData().getItemCount()];
        for (int i = 0; i < out.length; i++) out[i] = d.getClipData().getItemAt(i).getUri();
      } else if (d.getData() != null) out = new Uri[] {d.getData()};
    }
    picking.onReceiveValue(out);
    picking = null;
  }

  @Override public void onBackPressed() { if (web.canGoBack()) web.goBack(); else super.onBackPressed(); }

  /** Called by the page: saves a report in Downloads. */
  @JavascriptInterface public boolean save(String name, String type, String b64) {
    if (!name.matches("[\\w ,.-]{1,120}\\.(pdf|csv)")) return false;
    try {
      ContentValues v = new ContentValues();
      v.put(MediaStore.MediaColumns.DISPLAY_NAME, name);
      v.put(MediaStore.MediaColumns.MIME_TYPE, type);
      v.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS);
      Uri u = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
      try (OutputStream o = getContentResolver().openOutputStream(u)) { o.write(Base64.decode(b64, Base64.DEFAULT)); }
      return true;
    } catch (Exception e) { return false; }
  }
}
