#!/data/data/com.termux/files/usr/bin/bash
# Builds "Glass Desk" v1.7:
# - Hidden Apps section (hide/unhide apps from Applications, Recents, Spotlight & Dock)
# - Multi-instance widget engine (add the same widget type multiple times, each with independent position, size & settings)
# - Dedicated macOS Settings window for each individual widget
# - 6 Clock Faces (Classic White, Midnight Dark, Minimalist, Digital Bold, Flip Retro, Neon Glass) + per-clock timezone
# - Full-featured Photo Widget (single/multi-photo slideshow, interval, tap-next, Fill/Fit, frames, caption, filters)
# - Swipe down on home screen expands Nothing OS / Android Notification & Control Center shade
set -e
JAR="$HOME/sdk/android.jar"
[ -f "$JAR" ] || { echo "Missing $JAR"; exit 1; }
mkdir -p "$HOME/maclauncher" && cd "$HOME/maclauncher"
rm -rf out res res.zip classes.dex base.apk app.apk && mkdir -p out res/drawable

cat > res/drawable/ic_launcher.xml <<'VEOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp"
    android:height="108dp"
    android:viewportWidth="108"
    android:viewportHeight="108">
    <!-- Deep Sapphire rounded squircle backdrop -->
    <path
        android:fillColor="#0E224A"
        android:pathData="M24,6 L84,6 C94,6 102,14 102,24 L102,84 C102,94 94,102 84,102 L24,102 C14,102 6,94 6,84 L6,24 C6,14 14,6 24,6 Z"/>
    <!-- Subtle inner glass bezel -->
    <path
        android:fillColor="#1C4688"
        android:pathData="M26,10 L82,10 C90.8,10 98,17.2 98,26 L98,82 C98,90.8 90.8,98 82,98 L26,98 C17.2,98 10,90.8 10,82 L10,26 C10,17.2 17.2,10 26,10 Z"/>
    <!-- Layered liquid glass diamond pane (back) -->
    <path
        android:fillColor="#665AC8FA"
        android:pathData="M54,22 L84,52 L54,82 L24,52 Z"/>
    <!-- Front luminous crystal pane -->
    <path
        android:fillColor="#CCFFFFFF"
        android:pathData="M54,30 L76,52 L54,74 L32,52 Z"/>
    <!-- Inner prism cutout -->
    <path
        android:fillColor="#2D7CE0"
        android:pathData="M54,40 L66,52 L54,64 L42,52 Z"/>
    <!-- Specular liquid highlight drop -->
    <path
        android:fillColor="#EEFFFFFF"
        android:pathData="M54,44 C56.5,44 58.5,46 58.5,48.5 C58.5,51 56.5,53 54,53 C51.5,53 49.5,51 49.5,48.5 C49.5,46 51.5,44 54,44 Z"/>
    <!-- Subtle dock pill bar at bottom -->
    <path
        android:fillColor="#88FFFFFF"
        android:pathData="M34,84 L74,84 C76.2,84 78,85.8 78,88 C78,90.2 76.2,92 74,92 L34,92 C31.8,92 30,90.2 30,88 C30,85.8 31.8,84 34,84 Z"/>
</vector>
VEOF

cat > AndroidManifest.xml <<'EOF'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.me.glassdesk" android:versionCode="16" android:versionName="2.5">
<uses-sdk android:minSdkVersion="24" android:targetSdkVersion="29"/>
<uses-permission android:name="android.permission.WRITE_SETTINGS"/>
<uses-permission android:name="android.permission.EXPAND_STATUS_BAR"/>
<uses-permission android:name="android.permission.REQUEST_DELETE_PACKAGES"/>
<application android:label="Glass Desk" android:icon="@drawable/ic_launcher">
<activity android:name=".Main" android:exported="true" android:launchMode="singleTask"
 android:theme="@android:style/Theme.Material.NoActionBar"
 android:windowSoftInputMode="adjustNothing"
 android:configChanges="orientation|screenSize|screenLayout|smallestScreenSize|keyboardHidden">
<intent-filter><action android:name="android.intent.action.MAIN"/>
<category android:name="android.intent.category.HOME"/>
<category android:name="android.intent.category.DEFAULT"/>
<category android:name="android.intent.category.LAUNCHER"/></intent-filter>
</activity>
<service android:name=".MediaListener" android:label="Mac Media Sync" android:permission="android.permission.BIND_NOTIFICATION_LISTENER_SERVICE" android:exported="true">
<intent-filter><action android:name="android.service.notification.NotificationListenerService"/></intent-filter>
</service>
</application></manifest>
EOF

cat > MediaListener.java <<'EOF'
package com.me.glassdesk;
import android.service.notification.NotificationListenerService;
public class MediaListener extends NotificationListenerService {}
EOF

cat > Main.java <<'EOF'
package com.me.glassdesk;
import android.app.*;
import android.app.DownloadManager;
import android.appwidget.*;
import android.media.*;
import android.media.session.*;
import android.media.session.MediaController;
import android.content.*;
import android.content.pm.*;
import android.content.res.Configuration;
import android.graphics.*;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.*;
import android.provider.Settings;
import android.text.*;
import android.view.*;
import android.view.animation.DecelerateInterpolator;
import android.view.animation.OvershootInterpolator;
import android.widget.*;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.lang.reflect.Method;
import java.text.SimpleDateFormat;
import java.util.*;

public class Main extends Activity {
  static final int HOST_ID = 1024;
  static final int REQ_WALL = 1;
  static final int REQ_ICON = 2;
  static final int REQ_PHOTO_WIDGET = 3;
  static final int REQ_BIND_WIDGET = 11;
  static final int REQ_CONFIG_WIDGET = 12;

  FrameLayout root;
  View pad, cc, spot, modal;
  Bitmap wall, blur, liquidBlur;
  TextView barDate;
  ImageView batIconView;
  List<View> liveViews = new ArrayList<View>();
  List<PhotoWidgetView> photoViews = new ArrayList<PhotoWidgetView>();
  List<MacMusicWidgetView> musicViews = new ArrayList<MacMusicWidgetView>();
  String mediaTitle = "";
  String mediaArtist = "";
  Bitmap mediaArt = null;
  long mediaPos = 0, mediaDur = 0;
  boolean mediaPlaying = false;
  android.media.session.MediaController activeMediaCtrl = null;
  int ds = 50;
  boolean torch = false;
  List<ResolveInfo> apps = new ArrayList<ResolveInfo>();
  List<String> recents = new ArrayList<String>();
  Map<String,Bitmap> icons = new HashMap<String,Bitmap>();
  SharedPreferences sp;
  Handler h = new Handler();
  String pendingIconKey;
  String pendingPhotoWid;
  float touchDownX, touchDownY;
  int tickCount = 0;

  AppWidgetManager awm;
  AppWidgetHost awh;
  AppWidgetProviderInfo pendingWidgetInfo;
  int pendingWidgetId = -1;
  boolean brightnessPrompted = false;

  Runnable tick = new Runnable(){
    public void run(){
      pollMediaState();
      for(View v : liveViews) v.invalidate();
      for(PhotoWidgetView pv : photoViews) pv.onTickSecond();
      for(MacMusicWidgetView mv : musicViews) mv.invalidate();
      if(tickCount++ % 15 == 0) time();
      h.postDelayed(this, 1000);
    }
  };

  boolean hasMediaListenerAccess(){
    try{
      String enabled = Settings.Secure.getString(getContentResolver(), "enabled_notification_listeners");
      return enabled != null && enabled.contains(getPackageName());
    }catch(Exception e){ return false; }
  }

  void pollMediaState(){
    android.media.session.MediaController best = null;
    if(hasMediaListenerAccess()){
      try{
        MediaSessionManager msm = (MediaSessionManager)getSystemService(MEDIA_SESSION_SERVICE);
        List<android.media.session.MediaController> ctrls = msm.getActiveSessions(new ComponentName(this, MediaListener.class));
        if(ctrls != null && ctrls.size() > 0){
          for(android.media.session.MediaController mc : ctrls){
            PlaybackState ps = mc.getPlaybackState();
            if(ps != null && ps.getState() == PlaybackState.STATE_PLAYING){ best = mc; break; }
          }
          if(best == null) best = ctrls.get(0);
        }
      }catch(Exception e){}
    }
    activeMediaCtrl = best;
    if(best != null){
      PlaybackState ps = best.getPlaybackState();
      boolean playing = ps != null && ps.getState() == PlaybackState.STATE_PLAYING;
      mediaPlaying = playing;
      if(ps != null){
        long pos = ps.getPosition();
        if(playing && ps.getLastPositionUpdateTime() > 0){
          pos += (long)((SystemClock.elapsedRealtime() - ps.getLastPositionUpdateTime()) * ps.getPlaybackSpeed());
        }
        mediaPos = Math.max(0, pos);
      }
      MediaMetadata mm = best.getMetadata();
      if(mm != null){
        String t = mm.getString(MediaMetadata.METADATA_KEY_TITLE);
        String a = mm.getString(MediaMetadata.METADATA_KEY_ARTIST);
        if(a == null || a.length() == 0) a = mm.getString(MediaMetadata.METADATA_KEY_ALBUM_ARTIST);
        mediaTitle = t != null ? t : "";
        mediaArtist = a != null ? a : "";
        mediaDur = Math.max(0, mm.getLong(MediaMetadata.METADATA_KEY_DURATION));
        Bitmap art = mm.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART);
        if(art == null) art = mm.getBitmap(MediaMetadata.METADATA_KEY_ART);
        if(art == null) art = mm.getBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON);
        mediaArt = art;
      }
    } else {
      AudioManager am = (AudioManager)getSystemService(AUDIO_SERVICE);
      mediaPlaying = am != null && am.isMusicActive();
    }


  }

  void mediaTogglePlayPause(){
    if(activeMediaCtrl != null){
      try{
        PlaybackState ps = activeMediaCtrl.getPlaybackState();
        boolean isPlaying = ps != null && ps.getState() == PlaybackState.STATE_PLAYING;
        if(isPlaying) activeMediaCtrl.getTransportControls().pause();
        else activeMediaCtrl.getTransportControls().play();
        return;
      }catch(Exception e){}
    }
    sendMediaKey(KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE);
  }

  void mediaNext(){
    if(activeMediaCtrl != null){
      try{ activeMediaCtrl.getTransportControls().skipToNext(); return; }catch(Exception e){}
    }
    sendMediaKey(KeyEvent.KEYCODE_MEDIA_NEXT);
  }

  void mediaPrev(){
    if(activeMediaCtrl != null){
      try{ activeMediaCtrl.getTransportControls().skipToPrevious(); return; }catch(Exception e){}
    }
    sendMediaKey(KeyEvent.KEYCODE_MEDIA_PREVIOUS);
  }

  String fmtTime(long ms){
    if(ms < 0) ms = 0;
    long totalSec = ms / 1000;
    long m = totalSec / 60;
    long s = totalSec % 60;
    return m + ":" + (s < 10 ? "0" : "") + s;
  }

  public void onCreate(Bundle b){
    super.onCreate(b);
    sp = getSharedPreferences("s", 0);
    awm = AppWidgetManager.getInstance(this);
    awh = new AppWidgetHost(this, HOST_ID);
    ensureDefaultWidgets();
    setupEdgeToEdge();
  }

  protected void onStart(){
    super.onStart();
    try{ awh.startListening(); }catch(Exception e){}
  }

  protected void onStop(){
    super.onStop();
    try{ awh.stopListening(); }catch(Exception e){}
  }

  void ensureDefaultWidgets(){
    if(!sp.contains("w_list")){
      sp.edit()
        .putString("w_list", "clock:1,cal:1,weather:1,world:1")
        .putInt("w_seq", 10)
        .apply();
    }
  }

  List<String> getWidgetList(){
    String raw = sp.getString("w_list", "");
    List<String> out = new ArrayList<String>();
    if(raw == null || raw.trim().length() == 0) return out;
    String[] parts = raw.split(",");
    for(String s : parts){
      String t = s.trim();
      if(t.length() > 0) out.add(t);
    }
    return out;
  }

  void saveWidgetList(List<String> list){
    StringBuilder sb = new StringBuilder();
    for(int i = 0; i < list.size(); i++){
      if(i > 0) sb.append(",");
      sb.append(list.get(i));
    }
    sp.edit().putString("w_list", sb.toString()).apply();
  }

  String addWidgetInstance(String type){
    int seq = sp.getInt("w_seq", 10) + 1;
    String wid = type + ":" + seq;
    List<String> list = getWidgetList();
    list.add(wid);
    sp.edit().putInt("w_seq", seq).putBoolean("hide", false).apply();
    saveWidgetList(list);
    return wid;
  }

  void removeWidgetInstance(String wid){
    List<String> list = getWidgetList();
    list.remove(wid);
    saveWidgetList(list);
    layoutDesk();
  }

  // Expand Nothing OS / Android Control Center / Notification Shade
  void expandSystemControlCenter(boolean quickSettings){
    try{
      Object sbservice = getSystemService("statusbar");
      Class<?> statusbarManager = Class.forName("android.app.StatusBarManager");
      Method show = null;
      if(quickSettings){
        try{ show = statusbarManager.getMethod("expandSettingsPanel"); }catch(Exception e){}
      }
      if(show == null){
        show = statusbarManager.getMethod("expandNotificationsPanel");
      }
      show.invoke(sbservice);
    }catch(Exception e){
      try{
        Object sbservice = getSystemService("statusbar");
        Class<?> statusbarManager = Class.forName("android.app.StatusBarManager");
        Method show = statusbarManager.getMethod("expandNotificationsPanel");
        show.invoke(sbservice);
      }catch(Exception ex){
        Toast.makeText(this, "Could not expand system panel", Toast.LENGTH_SHORT).show();
      }
    }
  }

  void setupEdgeToEdge(){
    Window w = getWindow();
    w.addFlags(WindowManager.LayoutParams.FLAG_DRAWS_SYSTEM_BAR_BACKGROUNDS);
    w.clearFlags(WindowManager.LayoutParams.FLAG_TRANSLUCENT_STATUS | WindowManager.LayoutParams.FLAG_TRANSLUCENT_NAVIGATION | WindowManager.LayoutParams.FLAG_FULLSCREEN);
    w.setStatusBarColor(Color.TRANSPARENT);
    w.setNavigationBarColor(Color.TRANSPARENT);
    WindowManager.LayoutParams lp = w.getAttributes();
    lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE;
    if(Build.VERSION.SDK_INT >= 28){
      lp.layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES;
    }
    w.setAttributes(lp);
    if(Build.VERSION.SDK_INT >= 29){
      w.setNavigationBarContrastEnforced(false);
    }
    applySystemUi();
  }

  void applySystemUi(){
    int flags = View.SYSTEM_UI_FLAG_LAYOUT_STABLE
              | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
              | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
              | View.SYSTEM_UI_FLAG_FULLSCREEN;
    getWindow().getDecorView().setSystemUiVisibility(flags);
  }

  float getCurrentBrightness(){
    try{
      int sys = Settings.System.getInt(getContentResolver(), Settings.System.SCREEN_BRIGHTNESS);
      return Math.max(0.05f, Math.min(1f, sys / 255f));
    }catch(Exception e){ return 0.55f; }
  }

  void setBrightnessValue(float frac){
    float f = Math.max(0.02f, Math.min(1f, frac));
    if(Build.VERSION.SDK_INT >= 23 && !Settings.System.canWrite(this)){
      if(!brightnessPrompted){
        brightnessPrompted = true;
        Toast.makeText(this, "Allow 'Modify system settings' to control brightness", Toast.LENGTH_SHORT).show();
        go(new Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, Uri.parse("package:" + getPackageName())));
      }
      return;
    }
    try{
      Settings.System.putInt(getContentResolver(), Settings.System.SCREEN_BRIGHTNESS_MODE, Settings.System.SCREEN_BRIGHTNESS_MODE_MANUAL);
      Settings.System.putInt(getContentResolver(), Settings.System.SCREEN_BRIGHTNESS, Math.round(f * 255f));
    }catch(Exception e){}
  }

  protected void onResume(){
    super.onResume();
    brightnessPrompted = false;
    tickCount = 0;
    applySystemUi();
    load();
    build();
    h.removeCallbacks(tick);
    h.post(tick);
  }
  protected void onPause(){ super.onPause(); h.removeCallbacks(tick); }
  public void onConfigurationChanged(Configuration c){ super.onConfigurationChanged(c); build(); }
  public void onBackPressed(){ if(hasOverlay()) closeAllOverlays(); }
  protected void onNewIntent(Intent i){ super.onNewIntent(i); closeAllOverlays(); }
  public void onWindowFocusChanged(boolean f){ super.onWindowFocusChanged(f); if(f) applySystemUi(); }

  int dp(float v){ return (int)(v * getResources().getDisplayMetrics().density); }
  int pxToDp(int px){ return Math.max(1, (int)(px / getResources().getDisplayMetrics().density)); }
  boolean isLand(){ return root != null && root.getWidth() > root.getHeight(); }
  boolean isDarkUi(){ return sp.getBoolean("dark_ui", false); }
  boolean isLiquidGlass(){ return sp.getBoolean("liquid_glass", false); }

  int getNavInset(){
    int id = getResources().getIdentifier("navigation_bar_height", "dimen", "android");
    int px = id > 0 ? getResources().getDimensionPixelSize(id) : dp(20);
    return Math.min(px, dp(42));
  }

  void load(){
    final PackageManager pm = getPackageManager();
    apps = pm.queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER), 0);
    Collections.sort(apps, new ResolveInfo.DisplayNameComparator(pm));
  }
  String key(ResolveInfo r){ return r.activityInfo.packageName + "/" + r.activityInfo.name; }
  String name(ResolveInfo r){ return r.loadLabel(getPackageManager()).toString(); }

  Set<String> getHiddenApps(){
    Set<String> s = sp.getStringSet("hidden_apps", null);
    return s == null ? new HashSet<String>() : new HashSet<String>(s);
  }

  boolean isAppHidden(String k){
    Set<String> s = sp.getStringSet("hidden_apps", null);
    return s != null && s.contains(k);
  }

  void toggleHiddenApp(String k){
    Set<String> s = getHiddenApps();
    if(s.contains(k)){
      s.remove(k);
      Toast.makeText(this, "App unhidden", Toast.LENGTH_SHORT).show();
    } else {
      s.add(k);
      // Also remove from dock if hidden
      Set<String> d = sp.getStringSet("dock", null);
      if(d != null && d.contains(k)){
        d = new HashSet<String>(d);
        d.remove(k);
        sp.edit().putStringSet("dock", d).apply();
      }
      Toast.makeText(this, "App moved to Hidden", Toast.LENGTH_SHORT).show();
    }
    sp.edit().putStringSet("hidden_apps", s).apply();
    layoutDesk();
  }

  File customIconFile(String k){
    String fn = sp.getString("cicon_" + k, null);
    if(fn == null) return null;
    File f = new File(getFilesDir(), fn);
    return f.exists() ? f : null;
  }

  // ===== VECTOR MENU BAR & CONTROL CENTER ICONS =====

  Bitmap appleLogo(int s){
    Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setShadowLayer(s*0.06f, 0, s*0.02f, 0x80000000);
    // Outer translucent glass diamond
    p.setColor(0xd8ffffff);
    Path outer = new Path();
    outer.moveTo(s*0.50f, s*0.10f);
    outer.lineTo(s*0.88f, s*0.48f);
    outer.lineTo(s*0.50f, s*0.86f);
    outer.lineTo(s*0.12f, s*0.48f);
    outer.close();
    c.drawPath(outer, p);
    // Inner prism facet
    p.setShadowLayer(0, 0, 0, 0);
    p.setColor(0x8838a8ff);
    Path inner = new Path();
    inner.moveTo(s*0.50f, s*0.28f);
    inner.lineTo(s*0.70f, s*0.48f);
    inner.lineTo(s*0.50f, s*0.68f);
    inner.lineTo(s*0.30f, s*0.48f);
    inner.close();
    c.drawPath(inner, p);
    return b;
  }

  Bitmap batteryBarIcon(int pct, int w, int ht){
    Bitmap b = Bitmap.createBitmap(w, ht, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    float bw = w * 0.84f, bh = ht * 0.62f, top = (ht - bh) / 2f;
    p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(Math.max(1.5f, ht * 0.08f)); p.setColor(0xd8ffffff);
    c.drawRoundRect(new RectF(dp(1), top, bw, top + bh), bh*0.28f, bh*0.28f, p);
    p.setStyle(Paint.Style.FILL); p.setColor(0xc0ffffff);
    c.drawRoundRect(new RectF(bw + dp(1.5f), ht*0.37f, w - dp(1), ht*0.63f), dp(1.5f), dp(1.5f), p);
    float pad = Math.max(2.5f, ht * 0.14f);
    float maxFill = (bw - dp(1)) - pad * 2f;
    float fillW = Math.max(dp(2), maxFill * Math.max(0, Math.min(100, pct)) / 100f);
    p.setColor(pct <= 20 ? 0xffff453a : Color.WHITE);
    c.drawRoundRect(new RectF(dp(1) + pad, top + pad, dp(1) + pad + fillW, top + bh - pad), bh*0.16f, bh*0.16f, p);
    return b;
  }

  Bitmap wifiBarIcon(int s, int col){
    Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setColor(col); p.setStyle(Paint.Style.STROKE); p.setStrokeCap(Paint.Cap.ROUND); p.setStrokeWidth(s * 0.095f);
    float cx = s * 0.5f, cy = s * 0.78f;
    c.drawArc(new RectF(cx - s*0.42f, cy - s*0.42f, cx + s*0.42f, cy + s*0.42f), 225, 90, false, p);
    c.drawArc(new RectF(cx - s*0.27f, cy - s*0.27f, cx + s*0.27f, cy + s*0.27f), 225, 90, false, p);
    p.setStyle(Paint.Style.FILL); c.drawCircle(cx, cy - s*0.03f, s*0.085f, p);
    return b;
  }

  Bitmap btIcon(int s, int col){
    Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setColor(col); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(s*0.095f);
    p.setStrokeCap(Paint.Cap.ROUND); p.setStrokeJoin(Paint.Join.ROUND);
    Path pt = new Path();
    pt.moveTo(s*0.30f, s*0.32f); pt.lineTo(s*0.70f, s*0.66f); pt.lineTo(s*0.48f, s*0.84f);
    pt.lineTo(s*0.48f, s*0.16f); pt.lineTo(s*0.70f, s*0.34f); pt.lineTo(s*0.30f, s*0.68f);
    c.drawPath(pt, p); return b;
  }

  Bitmap searchBarIcon(int s){
    Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setColor(Color.WHITE); p.setStyle(Paint.Style.STROKE); p.setStrokeCap(Paint.Cap.ROUND); p.setStrokeWidth(s * 0.105f);
    c.drawCircle(s*0.44f, s*0.44f, s*0.26f, p); c.drawLine(s*0.64f, s*0.64f, s*0.84f, s*0.84f, p);
    return b;
  }

  Bitmap controlCenterBarIcon(int s){
    Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    float pillH = s * 0.30f;
    p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(s * 0.075f); p.setColor(Color.WHITE);
    c.drawRoundRect(new RectF(s*0.12f, s*0.16f, s*0.88f, s*0.16f + pillH), pillH/2f, pillH/2f, p);
    p.setStyle(Paint.Style.FILL); c.drawCircle(s*0.28f, s*0.16f + pillH/2f, pillH*0.36f, p);
    p.setStyle(Paint.Style.STROKE);
    c.drawRoundRect(new RectF(s*0.12f, s*0.54f, s*0.88f, s*0.54f + pillH), pillH/2f, pillH/2f, p);
    p.setStyle(Paint.Style.FILL); c.drawCircle(s*0.72f, s*0.54f + pillH/2f, pillH*0.36f, p);
    return b;
  }

  // ===== CUSTOM AUTHENTIC macOS CAPSULE SLIDER =====

  interface SliderListener { void onChanged(float fraction); }

  class MacSlider extends View {
    float value; boolean isSun; boolean darkMode; SliderListener listener;
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    MacSlider(float initial, boolean sunIcon, boolean dark, SliderListener l){
      super(Main.this); value = Math.max(0f, Math.min(1f, initial)); isSun = sunIcon; darkMode = dark; listener = l;
    }
    public boolean onTouchEvent(MotionEvent e){
      int act = e.getAction();
      if(act == MotionEvent.ACTION_DOWN || act == MotionEvent.ACTION_MOVE){
        getParent().requestDisallowInterceptTouchEvent(true);
        int w = getWidth(); float pad = getHeight() * 0.5f; float span = Math.max(1f, w - pad * 2f);
        value = Math.max(0f, Math.min(1f, (e.getX() - pad) / span));
        invalidate(); if(listener != null) listener.onChanged(value);
        return true;
      }
      return super.onTouchEvent(e);
    }
    protected void onDraw(Canvas c){
      float w = getWidth(), ht = getHeight(), r = ht / 2f;
      p.setStyle(Paint.Style.FILL); p.setColor(darkMode ? 0x33ffffff : 0x24000000);
      c.drawRoundRect(new RectF(0, 0, w, ht), r, r, p);
      p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(dp(0.8f)); p.setColor(darkMode ? 0x28ffffff : 0x22000000);
      c.drawRoundRect(new RectF(0.5f, 0.5f, w - 0.5f, ht - 0.5f), r, r, p);
      float thumbCx = r + (w - ht) * value;
      p.setStyle(Paint.Style.FILL); p.setColor(0xeeffffff);
      c.drawRoundRect(new RectF(0, 0, thumbCx + r, ht), r, r, p);
      p.setColor(0x22000000); c.drawCircle(thumbCx, r + dp(0.6f), r - dp(1.5f), p);
      p.setColor(Color.WHITE); c.drawCircle(thumbCx, r, r - dp(2f), p);
      float icx = r, icy = r;
      int glyphCol = value > 0.14f ? 0xff48484a : (darkMode ? 0xddffffff : 0xff3a3a3c);
      p.setColor(glyphCol);
      if(isSun){
        float sr = ht * 0.16f; c.drawCircle(icx, icy, sr, p);
        p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(dp(1.4f)); p.setStrokeCap(Paint.Cap.ROUND);
        for(int i = 0; i < 8; i++){
          double a = Math.toRadians(i * 45.0); float r1 = sr * 1.45f, r2 = sr * 2.05f;
          c.drawLine((float)(icx + Math.cos(a)*r1), (float)(icy + Math.sin(a)*r1), (float)(icx + Math.cos(a)*r2), (float)(icy + Math.sin(a)*r2), p);
        }
        p.setStyle(Paint.Style.FILL);
      } else {
        Path spk = new Path(); float u = ht * 0.14f;
        spk.moveTo(icx - u*1.5f, icy - u*0.65f); spk.lineTo(icx - u*0.6f, icy - u*0.65f);
        spk.lineTo(icx + u*0.4f, icy - u*1.45f); spk.lineTo(icx + u*0.4f, icy + u*1.45f);
        spk.lineTo(icx - u*0.6f, icy + u*0.65f); spk.lineTo(icx - u*1.5f, icy + u*0.65f);
        spk.close(); c.drawPath(spk, p);
        if(value > 0.05f){
          p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(dp(1.3f)); p.setStrokeCap(Paint.Cap.ROUND);
          c.drawArc(new RectF(icx + u*0.2f, icy - u*0.9f, icx + u*1.3f, icy + u*0.9f), -50, 100, false, p);
          if(value > 0.45f) c.drawArc(new RectF(icx + u*0.5f, icy - u*1.45f, icx + u*2.0f, icy + u*1.45f), -55, 110, false, p);
          p.setStyle(Paint.Style.FILL);
        }
      }
    }
  }

  // ===== macOS ICON RENDERING =====

  void finishMacIcon(Canvas c, int s){
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setShader(new LinearGradient(0, 0, 0, s*0.48f, 0x30ffffff, 0x00ffffff, Shader.TileMode.CLAMP));
    c.drawRoundRect(new RectF(0, 0, s, s), s*0.225f, s*0.225f, p);
    p.setShader(new LinearGradient(0, 0, 0, s, 0x70ffffff, 0x18000000, Shader.TileMode.CLAMP));
    p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(Math.max(1.5f, s*0.022f));
    float ins = s * 0.012f;
    c.drawRoundRect(new RectF(ins, ins, s-ins, s-ins), s*0.22f, s*0.22f, p);
  }

  Bitmap maskSquircle(Bitmap src, int s){
    Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Path p = new Path(); p.addRoundRect(new RectF(0, 0, s, s), s*.225f, s*.225f, Path.Direction.CW);
    c.clipPath(p);
    float k = Math.max((float)s/src.getWidth(), (float)s/src.getHeight());
    Matrix m = new Matrix(); m.setScale(k, k);
    m.postTranslate((s - src.getWidth()*k)/2f, (s - src.getHeight()*k)/2f);
    c.drawBitmap(src, m, new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG));
    finishMacIcon(c, s); return b;
  }

  Bitmap drawMacIcon(ResolveInfo r, int s){
    String pkg = r.activityInfo.packageName.toLowerCase(Locale.US);
    String lbl = name(r).toLowerCase(Locale.US);
    Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Path clip = new Path(); clip.addRoundRect(new RectF(0, 0, s, s), s*.225f, s*.225f, Path.Direction.CW);
    c.clipPath(clip);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);

    if(pkg.contains("dialer")||pkg.contains("telecom")||lbl.equals("phone")){
      p.setShader(new LinearGradient(0,0,0,s,0xff6ef07f,0xff1cc43d,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      Path ph=new Path();
      ph.moveTo(s*0.33f,s*0.24f); ph.cubicTo(s*0.27f,s*0.24f,s*0.22f,s*0.30f,s*0.23f,s*0.37f);
      ph.cubicTo(s*0.26f,s*0.57f,s*0.43f,s*0.74f,s*0.63f,s*0.77f); ph.cubicTo(s*0.70f,s*0.78f,s*0.76f,s*0.73f,s*0.76f,s*0.67f);
      ph.lineTo(s*0.76f,s*0.61f); ph.cubicTo(s*0.76f,s*0.58f,s*0.73f,s*0.55f,s*0.70f,s*0.55f);
      ph.lineTo(s*0.61f,s*0.55f); ph.cubicTo(s*0.58f,s*0.55f,s*0.56f,s*0.57f,s*0.55f,s*0.59f);
      ph.cubicTo(s*0.48f,s*0.56f,s*0.44f,s*0.52f,s*0.41f,s*0.45f); ph.cubicTo(s*0.43f,s*0.44f,s*0.45f,s*0.42f,s*0.45f,s*0.39f);
      ph.lineTo(s*0.45f,s*0.30f); ph.cubicTo(s*0.45f,s*0.27f,s*0.42f,s*0.24f,s*0.39f,s*0.24f); ph.close();
      p.setColor(0x30000000); c.save(); c.translate(0,s*0.03f); c.drawPath(ph,p); c.restore();
      p.setColor(Color.WHITE); c.drawPath(ph,p); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("mms")||pkg.contains("messaging")||lbl.equals("messages")){
      p.setShader(new LinearGradient(0,0,0,s,0xff75f584,0xff24c93d,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      Path bub=new Path(); bub.addOval(new RectF(s*0.16f,s*0.19f,s*0.84f,s*0.73f),Path.Direction.CW);
      Path tail=new Path(); tail.moveTo(s*0.32f,s*0.64f); tail.cubicTo(s*0.29f,s*0.75f,s*0.23f,s*0.80f,s*0.18f,s*0.81f);
      tail.cubicTo(s*0.30f,s*0.80f,s*0.41f,s*0.75f,s*0.46f,s*0.70f); tail.close();
      p.setColor(0x28000000); c.save(); c.translate(0,s*0.035f); c.drawPath(bub,p); c.drawPath(tail,p); c.restore();
      p.setShader(new LinearGradient(0,s*0.19f,0,s*0.81f,0xffffffff,0xffeef6ef,Shader.TileMode.CLAMP));
      c.drawPath(bub,p); c.drawPath(tail,p); p.setShader(null); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("whatsapp")){
      p.setShader(new LinearGradient(0,0,0,s,0xff62f07a,0xff1db954,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setColor(0x25000000); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(s*0.075f); c.drawCircle(s*0.50f,s*0.50f,s*0.27f,p);
      p.setColor(Color.WHITE); c.drawCircle(s*0.50f,s*0.48f,s*0.27f,p); p.setStyle(Paint.Style.FILL);
      Path tail=new Path(); tail.moveTo(s*0.28f,s*0.66f); tail.lineTo(s*0.20f,s*0.81f); tail.lineTo(s*0.40f,s*0.73f); tail.close();
      c.drawPath(tail,p); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(s*0.075f); p.setStrokeCap(Paint.Cap.ROUND);
      c.save(); c.rotate(-42,s*0.50f,s*0.48f); c.drawArc(new RectF(s*0.35f,s*0.37f,s*0.65f,s*0.67f),212,116,false,p);
      c.restore(); p.setStyle(Paint.Style.FILL); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("camera")||lbl.equals("camera")){
      p.setShader(new LinearGradient(0,0,0,s,0xfff2f3f7,0xff9ea3ae,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setColor(0x35000000); c.drawRoundRect(new RectF(s*0.14f,s*0.33f,s*0.86f,s*0.79f),s*0.09f,s*0.09f,p);
      p.setShader(new LinearGradient(0,s*0.24f,0,s*0.76f,0xff48484c,0xff1e1e21,Shader.TileMode.CLAMP));
      c.drawRoundRect(new RectF(s*0.14f,s*0.30f,s*0.86f,s*0.76f),s*0.09f,s*0.09f,p);
      c.drawRoundRect(new RectF(s*0.34f,s*0.22f,s*0.66f,s*0.35f),s*0.06f,s*0.06f,p); p.setShader(null);
      p.setShader(new LinearGradient(0,s*0.36f,0,s*0.70f,0xff9a9aa2,0xff3c3c42,Shader.TileMode.CLAMP)); c.drawCircle(s*0.50f,s*0.53f,s*0.175f,p); p.setShader(null);
      p.setColor(0xff141418); c.drawCircle(s*0.50f,s*0.53f,s*0.135f,p);
      p.setShader(new RadialGradient(s*0.47f,s*0.49f,s*0.12f,new int[]{0xff4da6ff,0xff1c3d8f,0xff0a0e1a},null,Shader.TileMode.CLAMP));
      c.drawCircle(s*0.50f,s*0.53f,s*0.105f,p); p.setShader(null);
      p.setColor(0xccffffff); c.drawCircle(s*0.46f,s*0.48f,s*0.032f,p);
      p.setColor(0x66aaddff); c.drawCircle(s*0.55f,s*0.58f,s*0.018f,p);
      p.setColor(0xffff9f0a); c.drawCircle(s*0.75f,s*0.39f,s*0.032f,p); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("photos")||pkg.contains("gallery")||lbl.equals("photos")||lbl.equals("gallery")){
      p.setShader(new LinearGradient(0,0,0,s,0xffffffff,0xfff0f2f7,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      int[] pc={0xffff9500,0xffffcc00,0xff34c759,0xff32ade6,0xff007aff,0xff5856d6,0xffaf52de,0xffff2d55};
      for(int i=0;i<8;i++){ c.save(); c.rotate(i*45f,s*0.5f,s*0.5f); p.setColor(pc[i]); p.setAlpha(205);
        c.drawRoundRect(new RectF(s*0.405f,s*0.12f,s*0.595f,s*0.47f),s*0.095f,s*0.095f,p); c.restore(); }
      p.setAlpha(255); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("chrome")||pkg.contains("browser")||pkg.contains("firefox")||pkg.contains("opera")||lbl.contains("browser")){
      p.setShader(new LinearGradient(0,0,0,s,0xffffffff,0xffe6e9f0,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setShader(new LinearGradient(0,s*0.09f,0,s*0.91f,0xff38c8ff,0xff0066eb,Shader.TileMode.CLAMP)); c.drawCircle(s*0.5f,s*0.5f,s*0.41f,p); p.setShader(null);
      p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(s*0.015f); p.setColor(0x44002a66); c.drawCircle(s*0.5f,s*0.5f,s*0.41f,p);
      p.setColor(0xd8ffffff); p.setStrokeWidth(s*0.016f); p.setStrokeCap(Paint.Cap.ROUND);
      for(int i=0;i<24;i++){ c.save(); c.rotate(i*15f,s*0.5f,s*0.5f); c.drawLine(s*0.5f,s*0.125f,s*0.5f,i%2==0?s*0.20f:s*0.165f,p); c.restore(); }
      p.setStyle(Paint.Style.FILL);
      c.save(); c.translate(0,s*0.025f); c.rotate(45,s*0.5f,s*0.5f);
      Path sh=new Path(); sh.moveTo(s*0.5f,s*0.15f); sh.lineTo(s*0.575f,s*0.5f); sh.lineTo(s*0.5f,s*0.85f); sh.lineTo(s*0.425f,s*0.5f); sh.close();
      p.setColor(0x44000000); c.drawPath(sh,p); c.restore();
      c.save(); c.rotate(45,s*0.5f,s*0.5f);
      Path r1=new Path(); r1.moveTo(s*0.5f,s*0.15f); r1.lineTo(s*0.575f,s*0.5f); r1.lineTo(s*0.5f,s*0.5f); r1.close(); p.setColor(0xffff3b30); c.drawPath(r1,p);
      Path r2=new Path(); r2.moveTo(s*0.5f,s*0.15f); r2.lineTo(s*0.425f,s*0.5f); r2.lineTo(s*0.5f,s*0.5f); r2.close(); p.setColor(0xffd9261c); c.drawPath(r2,p);
      Path w1=new Path(); w1.moveTo(s*0.5f,s*0.85f); w1.lineTo(s*0.575f,s*0.5f); w1.lineTo(s*0.5f,s*0.5f); w1.close(); p.setColor(0xffffffff); c.drawPath(w1,p);
      Path w2=new Path(); w2.moveTo(s*0.5f,s*0.85f); w2.lineTo(s*0.425f,s*0.5f); w2.lineTo(s*0.5f,s*0.5f); w2.close(); p.setColor(0xffdce2ea); c.drawPath(w2,p);
      c.restore(); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("settings")||lbl.equals("settings")){
      p.setShader(new LinearGradient(0,0,0,s,0xffe3e5ea,0xff969aa3,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null); p.setColor(0xff3c3d42);
      for(int i=0;i<18;i++){ c.save(); c.rotate(i*20f,s*0.5f,s*0.5f); c.drawRoundRect(new RectF(s*0.465f,s*0.11f,s*0.535f,s*0.23f),s*0.02f,s*0.02f,p); c.restore(); }
      p.setShader(new LinearGradient(0,s*0.16f,0,s*0.84f,0xff686a70,0xff2c2d30,Shader.TileMode.CLAMP)); c.drawCircle(s*0.5f,s*0.5f,s*0.32f,p); p.setShader(null);
      p.setShader(new LinearGradient(0,s*0.25f,0,s*0.75f,0xffd8dae0,0xff8e9199,Shader.TileMode.CLAMP)); c.drawCircle(s*0.5f,s*0.5f,s*0.23f,p); p.setShader(null);
      p.setColor(0xff3c3d42);
      for(int i=0;i<3;i++){ c.save(); c.rotate(i*120f+30f,s*0.5f,s*0.5f); c.drawRect(s*0.465f,s*0.26f,s*0.535f,s*0.74f,p); c.restore(); }
      c.drawCircle(s*0.5f,s*0.5f,s*0.11f,p); p.setColor(0xffc7c9d1); c.drawCircle(s*0.5f,s*0.5f,s*0.055f,p); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("deskclock")||pkg.contains("clock")||lbl.equals("clock")){
      p.setShader(new LinearGradient(0,0,0,s,0xff3a3a3e,0xff121214,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setColor(Color.WHITE); c.drawCircle(s*0.5f,s*0.5f,s*0.40f,p);
      p.setColor(0xff1c1c1e); p.setStrokeWidth(s*0.026f); p.setStrokeCap(Paint.Cap.ROUND);
      for(int i=0;i<12;i++){ c.save(); c.rotate(i*30f,s*0.5f,s*0.5f); c.drawLine(s*0.5f,s*0.145f,s*0.5f,i%3==0?s*0.215f:s*0.185f,p); c.restore(); }
      p.setStrokeWidth(s*0.042f); c.drawLine(s*0.5f,s*0.5f,s*0.5f,s*0.27f,p); c.drawLine(s*0.5f,s*0.5f,s*0.69f,s*0.5f,p);
      p.setColor(0xffff9500); p.setStrokeWidth(s*0.02f); c.drawLine(s*0.5f,s*0.5f,s*0.33f,s*0.67f,p); c.drawCircle(s*0.5f,s*0.5f,s*0.036f,p);
      finishMacIcon(c,s); return b;
    }
    if(pkg.contains("calendar")||lbl.equals("calendar")){
      p.setShader(new LinearGradient(0,0,0,s,0xffffffff,0xffeceef2,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setShader(new LinearGradient(0,0,0,s*0.31f,0xffff4f44,0xffd9251b,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s*0.31f,p); p.setShader(null);
      p.setColor(Color.WHITE); p.setTextSize(s*0.165f); p.setTextAlign(Paint.Align.CENTER); p.setTypeface(Typeface.DEFAULT_BOLD);
      c.drawText(new SimpleDateFormat("EEE",Locale.US).format(new Date()).toUpperCase(Locale.US),s*0.5f,s*0.225f,p);
      p.setColor(0xff1c1c1e); p.setTextSize(s*0.47f); p.setTypeface(Typeface.create(Typeface.SANS_SERIF,Typeface.NORMAL));
      c.drawText(String.valueOf(Calendar.getInstance().get(Calendar.DAY_OF_MONTH)),s*0.5f,s*0.80f,p); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("calculator")||lbl.equals("calculator")){
      p.setShader(new LinearGradient(0,0,0,s,0xff424247,0xff1b1b1e,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setColor(0xff2c2c30); c.drawRoundRect(new RectF(s*0.14f,s*0.14f,s*0.86f,s*0.35f),s*0.06f,s*0.06f,p);
      int[] bc={0xff75757a,0xff75757a,0xffff9f0a, 0xff5a5a5e,0xff5a5a5e,0xffff9f0a};
      for(int k=0;k<6;k++){ p.setColor(bc[k]); c.drawCircle(s*(0.26f+0.24f*(k%3)),s*(0.52f+0.23f*(k/3)),s*0.095f,p); }
      finishMacIcon(c,s); return b;
    }
    if(pkg.contains("notes")||pkg.contains("keep")||lbl.contains("notes")){
      c.drawColor(Color.WHITE);
      p.setShader(new LinearGradient(0,0,0,s*0.29f,0xffffdb33,0xfff2b800,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s*0.29f,p); p.setShader(null);
      p.setColor(0x33000000); c.drawRect(0,s*0.29f,s,s*0.31f,p); p.setColor(0xffd5d5dc); p.setStrokeWidth(s*0.022f);
      c.drawLine(s*0.13f,s*0.48f,s*0.87f,s*0.48f,p); c.drawLine(s*0.13f,s*0.64f,s*0.87f,s*0.64f,p); c.drawLine(s*0.13f,s*0.80f,s*0.87f,s*0.80f,p);
      finishMacIcon(c,s); return b;
    }
    if(pkg.contains("music")||pkg.contains("spotify")||lbl.equals("music")){
      p.setShader(new LinearGradient(0,0,0,s,0xffff5c77,0xfff51936,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      Path note=new Path();
      note.moveTo(s*0.37f,s*0.28f); note.lineTo(s*0.72f,s*0.20f); note.lineTo(s*0.72f,s*0.31f); note.lineTo(s*0.37f,s*0.39f); note.close();
      note.addRect(s*0.37f,s*0.28f,s*0.44f,s*0.69f,Path.Direction.CW); note.addRect(s*0.65f,s*0.21f,s*0.72f,s*0.62f,Path.Direction.CW);
      note.addOval(new RectF(s*0.23f,s*0.61f,s*0.44f,s*0.76f),Path.Direction.CW); note.addOval(new RectF(s*0.51f,s*0.54f,s*0.72f,s*0.69f),Path.Direction.CW);
      p.setColor(0x30000000); c.save(); c.translate(0,s*0.03f); c.drawPath(note,p); c.restore();
      p.setColor(Color.WHITE); c.drawPath(note,p); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("gm")||pkg.contains("mail")||lbl.equals("gmail")||lbl.equals("mail")){
      p.setShader(new LinearGradient(0,0,0,s,0xff1c76ff,0xff5ccdff,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setColor(0x2a000000); c.drawRoundRect(new RectF(s*0.14f,s*0.29f,s*0.86f,s*0.77f),s*0.065f,s*0.065f,p);
      p.setColor(Color.WHITE); c.drawRoundRect(new RectF(s*0.14f,s*0.26f,s*0.86f,s*0.74f),s*0.065f,s*0.065f,p);
      p.setColor(0xff2c8eff); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(s*0.036f); p.setStrokeJoin(Paint.Join.ROUND);
      Path env=new Path(); env.moveTo(s*0.16f,s*0.29f); env.lineTo(s*0.50f,s*0.56f); env.lineTo(s*0.84f,s*0.29f);
      c.drawPath(env,p); p.setStyle(Paint.Style.FILL); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("youtube")){
      p.setShader(new LinearGradient(0,0,0,s,0xffff473d,0xffc70815,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      Path tri=new Path(); tri.moveTo(s*0.38f,s*0.30f); tri.lineTo(s*0.73f,s*0.50f); tri.lineTo(s*0.38f,s*0.70f); tri.close();
      p.setColor(0x30000000); c.save(); c.translate(0,s*0.03f); c.drawPath(tri,p); c.restore();
      p.setColor(Color.WHITE); c.drawPath(tri,p); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("maps")||lbl.equals("maps")){
      c.drawColor(0xfff5f5f7);
      p.setColor(0xff62d962); c.drawRect(0,0,s*0.52f,s*0.54f,p); p.setColor(0xffffd426); c.drawRect(0,s*0.50f,s,s*0.64f,p);
      p.setColor(0xff0a84ff); c.drawRect(s*0.56f,0,s*0.73f,s,p); p.setColor(0x30000000); c.drawCircle(s*0.645f,s*0.585f,s*0.165f,p);
      p.setColor(Color.WHITE); c.drawCircle(s*0.645f,s*0.56f,s*0.165f,p); p.setColor(0xff007aff); c.drawCircle(s*0.645f,s*0.56f,s*0.115f,p);
      finishMacIcon(c,s); return b;
    }
    if(pkg.contains("files")||pkg.contains("documentsui")||lbl.contains("files")){
      p.setShader(new LinearGradient(0,0,0,s,0xff5ccdff,0xff1278f5,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      Path right=new Path(); right.moveTo(s*0.54f,0); right.lineTo(s,0); right.lineTo(s,s); right.lineTo(s*0.50f,s);
      right.cubicTo(s*0.44f,s*0.75f,s*0.46f,s*0.60f,s*0.54f,s*0.58f); right.lineTo(s*0.44f,s*0.58f);
      right.cubicTo(s*0.44f,s*0.36f,s*0.49f,s*0.16f,s*0.54f,0); right.close();
      p.setShader(new LinearGradient(0,0,0,s,0xffffffff,0xffe4e8f0,Shader.TileMode.CLAMP)); c.drawPath(right,p); p.setShader(null);
      p.setColor(0xff1c222e); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(s*0.055f); p.setStrokeCap(Paint.Cap.ROUND);
      c.drawLine(s*0.30f,s*0.31f,s*0.30f,s*0.43f,p); c.drawLine(s*0.70f,s*0.31f,s*0.70f,s*0.43f,p);
      c.drawArc(new RectF(s*0.24f,s*0.48f,s*0.76f,s*0.76f),22,136,false,p); p.setStyle(Paint.Style.FILL); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("weather")||lbl.contains("weather")){
      p.setShader(new LinearGradient(0,0,0,s,0xff196ae8,0xff6bd4ff,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setShader(new RadialGradient(s*0.62f,s*0.38f,s*0.18f,0xffffea66,0xffffb800,Shader.TileMode.CLAMP)); c.drawCircle(s*0.62f,s*0.38f,s*0.17f,p); p.setShader(null);
      p.setColor(0xf4ffffff); c.drawCircle(s*0.36f,s*0.61f,s*0.155f,p); c.drawCircle(s*0.54f,s*0.56f,s*0.19f,p);
      c.drawCircle(s*0.69f,s*0.63f,s*0.13f,p); c.drawRect(s*0.36f,s*0.56f,s*0.69f,s*0.76f,p); finishMacIcon(c,s); return b;
    }
    if(pkg.contains("vending")||lbl.contains("play store")||lbl.contains("app store")){
      p.setShader(new LinearGradient(0,0,0,s,0xff35c3ff,0xff006be6,Shader.TileMode.CLAMP)); c.drawRect(0,0,s,s,p); p.setShader(null);
      p.setColor(Color.WHITE); p.setStrokeWidth(s*0.085f); p.setStrokeCap(Paint.Cap.ROUND);
      c.drawLine(s*0.50f,s*0.22f,s*0.26f,s*0.75f,p); c.drawLine(s*0.50f,s*0.22f,s*0.74f,s*0.75f,p); c.drawLine(s*0.22f,s*0.60f,s*0.78f,s*0.60f,p);
      finishMacIcon(c,s); return b;
    }
    return null;
  }

  Bitmap icon(ResolveInfo r){
    String k = key(r);
    Bitmap b = icons.get(k); if(b != null) return b;
    int s = dp(64);
    File cf = customIconFile(k);
    if(cf != null){
      try{
        Bitmap raw = BitmapFactory.decodeFile(cf.getAbsolutePath());
        if(raw != null){ b = maskSquircle(raw, s); icons.put(k, b); return b; }
      }catch(Exception e){}
    }
    if(sp.getBoolean("mac_icons", true)){
      Bitmap mac = drawMacIcon(r, s);
      if(mac != null){ icons.put(k, mac); return mac; }
    }
    b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b); Path p = new Path();
    p.addRoundRect(new RectF(0, 0, s, s), s*.225f, s*.225f, Path.Direction.CW);
    c.clipPath(p); c.drawColor(Color.WHITE);
    Drawable d = r.loadIcon(getPackageManager());
    if(Build.VERSION.SDK_INT >= 26 && d instanceof android.graphics.drawable.AdaptiveIconDrawable){
      android.graphics.drawable.AdaptiveIconDrawable a = (android.graphics.drawable.AdaptiveIconDrawable)d;
      for(Drawable x : new Drawable[]{a.getBackground(), a.getForeground()})
        if(x != null){ x.setBounds(-s/4, -s/4, s+s/4, s+s/4); x.draw(c); }
    } else { d.setBounds(s/10, s/10, s-s/10, s-s/10); d.draw(c); }
    finishMacIcon(c, s); icons.put(k, b); return b;
  }

  // ===== WALLPAPER & BLUR =====

  void makeWall(int w, int ht){
    wall = Bitmap.createBitmap(w, ht, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(wall); Paint p = new Paint(3); Bitmap photo = null;
    String u = sp.getString("wall", null);
    if(u != null) try{
      BitmapFactory.Options o = new BitmapFactory.Options(); o.inSampleSize = 2;
      InputStream in = getContentResolver().openInputStream(Uri.parse(u));
      photo = BitmapFactory.decodeStream(in, null, o); in.close();
    }catch(Exception e){}
    if(photo != null){
      float k = Math.max((float)w/photo.getWidth(), (float)ht/photo.getHeight());
      Matrix m = new Matrix(); m.setScale(k, k);
      m.postTranslate((w - photo.getWidth()*k)/2, (ht - photo.getHeight()*k)/2);
      c.drawBitmap(photo, m, p);
    } else {
      p.setShader(new LinearGradient(0, 0, w, ht, new int[]{0xff0c2461, 0xff1e6fc9, 0xff62b6ea, 0xffe8c6a8}, null, Shader.TileMode.CLAMP));
      c.drawPaint(p); p.setShader(null);
      p.setColor(0x558fe8ff); c.drawCircle(w*.18f, ht*.76f, w*.48f, p);
      p.setColor(0x44a67dff); c.drawCircle(w*.88f, ht*.24f, w*.38f, p);
    }
    blur = soften(Bitmap.createScaledBitmap(wall, Math.max(1, w/8), Math.max(1, ht/8), true));
    liquidBlur = softenLight(Bitmap.createScaledBitmap(wall, Math.max(1, w/3), Math.max(1, ht/3), true));
  }

  Bitmap softenLight(Bitmap b){
    int w = b.getWidth(), ht = b.getHeight(), R = 2;
    int[] in = new int[w*ht], out = new int[w*ht]; b.getPixels(in, 0, w, 0, 0, w, ht);
    for(int pass = 0; pass < 2; pass++){
      boolean hz = pass % 2 == 0;
      for(int y = 0; y < ht; y++) for(int x = 0; x < w; x++){
        int r = 0, g = 0, bl = 0;
        for(int k = -R; k <= R; k++){
          int xx = hz ? Math.max(0, Math.min(w-1, x+k)) : x;
          int yy = hz ? y : Math.max(0, Math.min(ht-1, y+k));
          int col = in[yy*w + xx]; r += col>>16&255; g += col>>8&255; bl += col&255;
        }
        int n = 2*R + 1; out[y*w + x] = Color.rgb(r/n, g/n, bl/n);
      }
      int[] t = in; in = out; out = t;
    }
    return Bitmap.createBitmap(in, w, ht, Bitmap.Config.ARGB_8888);
  }

  Bitmap soften(Bitmap b){
    int w = b.getWidth(), ht = b.getHeight(), R = 5;
    int[] in = new int[w*ht], out = new int[w*ht]; b.getPixels(in, 0, w, 0, 0, w, ht);
    for(int pass = 0; pass < 6; pass++){
      boolean hz = pass % 2 == 0;
      for(int y = 0; y < ht; y++) for(int x = 0; x < w; x++){
        int r = 0, g = 0, bl = 0;
        for(int k = -R; k <= R; k++){
          int xx = hz ? Math.max(0, Math.min(w-1, x+k)) : x;
          int yy = hz ? y : Math.max(0, Math.min(ht-1, y+k));
          int col = in[yy*w + xx]; r += col>>16&255; g += col>>8&255; bl += col&255;
        }
        int n = 2*R + 1; out[y*w + x] = Color.rgb(r/n, g/n, bl/n);
      }
      int[] t = in; in = out; out = t;
    }
    return Bitmap.createBitmap(in, w, ht, Bitmap.Config.ARGB_8888);
  }

  // ===== FROSTED GLASS CONTAINER =====

  void drawLiquidGlassSurface(Canvas c, View v, RectF q, float r, int baseTint, boolean bottomLineOnly){
    Bitmap srcBmp = liquidBlur != null ? liquidBlur : blur;
    if(srcBmp == null || wall == null) return;
    int[] a = new int[2], o = new int[2]; v.getLocationInWindow(a); root.getLocationInWindow(o);
    float w = q.width(), ht = q.height();
    Paint lp = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);

    // 1. Clear refractive lens magnification (1.06x zoom centered on the glass pill/card)
    BitmapShader s = new BitmapShader(srcBmp, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
    Matrix m = new Matrix();
    float sx = (float)wall.getWidth() / srcBmp.getWidth();
    float sy = (float)wall.getHeight() / srcBmp.getHeight();
    m.setScale(sx, sy);
    m.postTranslate(o[0] - a[0], o[1] - a[1]);
    if(!bottomLineOnly){
      m.postScale(1.06f, 1.06f, w / 2f, ht / 2f);
    }
    s.setLocalMatrix(m);
    lp.setShader(s);

    if(bottomLineOnly){
      c.drawRect(q, lp);
      lp.setShader(null);
      lp.setColor(isDarkUi() ? 0x26080c14 : 0x22ffffff);
      c.drawRect(q, lp);
      // Crisp liquid meniscus bottom highlight
      lp.setShader(new LinearGradient(0, 0, w, 0, new int[]{0x22ffffff, 0x88ffffff, 0x5599ddff, 0x22ffffff}, null, Shader.TileMode.CLAMP));
      c.drawRect(0, ht - dp(1f), w, ht, lp);
      return;
    }

    c.drawRoundRect(q, r, r, lp);
    lp.setShader(null);

    // 2. Ultra-translucent crystal body tint (preserves clarity while keeping text readable)
    int alpha = (baseTint >>> 24) & 0xff;
    int rgb = baseTint & 0x00ffffff;
    int liqAlpha = alpha > 0xa0 ? Math.min(0x88, (int)(alpha * 0.56f)) : Math.max(0x18, (int)(alpha * 0.65f));
    lp.setColor((liqAlpha << 24) | rgb);
    c.drawRoundRect(q, r, r, lp);

    // 3. Top wet-gloss specular highlight sheen
    c.save();
    Path clip = new Path(); clip.addRoundRect(q, r, r, Path.Direction.CW); c.clipPath(clip);
    lp.setShader(new LinearGradient(0, q.top, 0, q.top + ht * 0.42f, 0x48ffffff, 0x00ffffff, Shader.TileMode.CLAMP));
    c.drawRect(q.left, q.top, q.right, q.top + ht * 0.42f, lp);
    // Subtle bottom caustics reflection
    lp.setShader(new LinearGradient(0, q.bottom - ht * 0.24f, 0, q.bottom, 0x00ffffff, 0x26a8e0ff, Shader.TileMode.CLAMP));
    c.drawRect(q.left, q.bottom - ht * 0.24f, q.right, q.bottom, lp);
    c.restore();
    lp.setShader(null);

    // 4. Inner prismatic refraction rim (subtle cyan/white bevel)
    lp.setStyle(Paint.Style.STROKE);
    lp.setStrokeWidth(dp(1.6f));
    lp.setShader(new LinearGradient(q.left, q.top, q.right, q.bottom,
      new int[]{0xccffffff, 0x44a8dcff, 0x22ffffff, 0xaaeeffff}, null, Shader.TileMode.CLAMP));
    RectF inner = new RectF(q.left + dp(0.8f), q.top + dp(0.8f), q.right - dp(0.8f), q.bottom - dp(0.8f));
    c.drawRoundRect(inner, Math.max(0, r - dp(0.8f)), Math.max(0, r - dp(0.8f)), lp);
    lp.setShader(null);

    // 5. Crisp outer specular glass edge
    lp.setStrokeWidth(dp(0.8f));
    lp.setColor(0x66ffffff);
    c.drawRoundRect(q, r, r, lp);
    lp.setStyle(Paint.Style.FILL);
  }

  class Glass extends LinearLayout {
    int tint = 0x36ffffff; int strokeColor = 0x55ffffff; boolean bottomLineOnly = false;
    float r; Paint p = new Paint(3), t = new Paint(1);
    Glass(float radius){ super(Main.this); r = dp(radius); setWillNotDraw(false); }
    protected void onDraw(Canvas c){
      if(blur == null || wall == null) return;
      RectF q = bottomLineOnly ? new RectF(0, 0, getWidth(), getHeight()) : new RectF(1, 1, getWidth()-1, getHeight()-1);
      if(isLiquidGlass()){
        drawLiquidGlassSurface(c, this, q, r, tint, bottomLineOnly);
        return;
      }
      int[] a = new int[2], o = new int[2]; getLocationInWindow(a); root.getLocationInWindow(o);
      BitmapShader s = new BitmapShader(blur, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
      Matrix m = new Matrix();
      m.setScale((float)wall.getWidth()/blur.getWidth(), (float)wall.getHeight()/blur.getHeight());
      m.postTranslate(o[0]-a[0], o[1]-a[1]); s.setLocalMatrix(m); p.setShader(s);
      if(bottomLineOnly){
        c.drawRect(q, p); t.setStyle(Paint.Style.FILL); t.setColor(tint); c.drawRect(q, t);
        t.setColor(0x28ffffff); c.drawRect(0, getHeight()-dp(0.75f), getWidth(), getHeight(), t);
      } else {
        c.drawRoundRect(q, r, r, p); t.setStyle(Paint.Style.FILL); t.setColor(tint); c.drawRoundRect(q, r, r, t);
        if(strokeColor != 0){ t.setStyle(Paint.Style.STROKE); t.setStrokeWidth(dp(1)); t.setColor(strokeColor); c.drawRoundRect(q, r, r, t); }
      }
    }
  }

  // ===== 6 CLOCK FACES WIDGET VIEW =====
  // Faces: 0=Classic White, 1=Midnight Dark, 2=Minimalist Dots, 3=Digital Bold, 4=Flip Retro, 5=Neon Glass

  static final String[] CLOCK_FACE_NAMES = {"Classic White", "Midnight Dark", "Minimalist", "Digital Bold", "Flip Retro", "Neon Glass"};
  static final String[][] CLOCK_TZ_LIST = {
    {"Local Time", ""},
    {"Kolkata", "Asia/Kolkata"},
    {"London", "Europe/London"},
    {"New York", "America/New_York"},
    {"Tokyo", "Asia/Tokyo"},
    {"Dubai", "Asia/Dubai"},
    {"Sydney", "Australia/Sydney"}
  };

  class MacClockFaceView extends View {
    final int face;
    final String tzId;
    final boolean use24h;
    final boolean mini;
    final boolean darkCard;
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);

    MacClockFaceView(int f, String tz, boolean h24, boolean isMini, boolean dark){
      super(Main.this); face = f; tzId = tz; use24h = h24; mini = isMini; darkCard = dark;
    }

    protected void onDraw(Canvas c){
      int w = getWidth(), ht = getHeight();
      float cx = w/2f, cy = ht/2f, rad = Math.min(w, ht) * 0.44f;
      Calendar cal = (tzId == null || tzId.length() == 0) ? Calendar.getInstance() : Calendar.getInstance(TimeZone.getTimeZone(tzId));
      int hr24 = cal.get(Calendar.HOUR_OF_DAY), hr = cal.get(Calendar.HOUR), mn = cal.get(Calendar.MINUTE), sec = cal.get(Calendar.SECOND);

      // Face 3: Digital Bold
      if(face == 3 && !mini){
        String fmt = use24h ? "HH:mm" : "h:mm";
        SimpleDateFormat sdf = new SimpleDateFormat(fmt, Locale.US);
        SimpleDateFormat dayF = new SimpleDateFormat("EEEE, MMM d", Locale.US);
        if(tzId != null && tzId.length() > 0){ sdf.setTimeZone(TimeZone.getTimeZone(tzId)); dayF.setTimeZone(TimeZone.getTimeZone(tzId)); }
        p.setTextAlign(Paint.Align.CENTER);
        p.setColor(darkCard ? Color.WHITE : 0xff1d1d1f);
        p.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD));
        p.setTextSize(Math.min(w * 0.30f, ht * 0.34f));
        c.drawText(sdf.format(cal.getTime()), cx, cy + p.getTextSize()*0.18f, p);
        p.setTextSize(Math.min(w * 0.10f, ht * 0.11f));
        p.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL));
        p.setColor(darkCard ? 0xbbffffff : 0x881d1d1f);
        c.drawText(dayF.format(cal.getTime()), cx, cy + Math.min(w, ht)*0.27f, p);
        return;
      }

      // Face 4: Flip Retro
      if(face == 4 && !mini){
        int dispH = use24h ? hr24 : (hr == 0 ? 12 : hr);
        String hs = String.format(Locale.US, "%02d", dispH);
        String ms = String.format(Locale.US, "%02d", mn);
        float pad = Math.min(w, ht) * 0.08f;
        float gap = pad * 0.6f;
        float tileW = (w - pad*2f - gap) / 2f;
        float tileH = Math.min(ht * 0.68f, tileW * 1.15f);
        float top = (ht - tileH) / 2f;
        float rr = Math.min(tileW, tileH) * 0.16f;
        p.setStyle(Paint.Style.FILL);
        p.setColor(0xff18191e);
        c.drawRoundRect(new RectF(pad, top, pad + tileW, top + tileH), rr, rr, p);
        c.drawRoundRect(new RectF(pad + tileW + gap, top, pad + tileW*2f + gap, top + tileH), rr, rr, p);
        p.setColor(0xfff5f5f7); p.setTextAlign(Paint.Align.CENTER);
        p.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD));
        p.setTextSize(tileH * 0.56f);
        Paint.FontMetrics fm = p.getFontMetrics();
        float yOff = -(fm.ascent + fm.descent) / 2f;
        c.drawText(hs, pad + tileW/2f, top + tileH/2f + yOff, p);
        c.drawText(ms, pad + tileW + gap + tileW/2f, top + tileH/2f + yOff, p);
        // Flip hinge line
        p.setColor(0x99000000);
        c.drawRect(pad, top + tileH/2f - dp(1), pad + tileW, top + tileH/2f + dp(1), p);
        c.drawRect(pad + tileW + gap, top + tileH/2f - dp(1), pad + tileW*2f + gap, top + tileH/2f + dp(1), p);
        return;
      }

      // Analog Faces: 0=Classic White, 1=Midnight Dark, 2=Minimalist, 5=Neon Glass
      boolean night = mini ? (hr24 < 6 || hr24 >= 18) : (face == 1 || face == 5);
      int bgCol = (face == 5 && !mini) ? 0x330a1830 : (night ? 0xff1c1c1e : 0xfffafafc);
      int fgCol = (face == 5 && !mini) ? 0xff64d2ff : (night ? 0xfff2f2f7 : 0xff1d1d1f);
      int secCol = (face == 5 && !mini) ? 0xffff375f : 0xffff9500;

      p.setStyle(Paint.Style.FILL); p.setColor(bgCol);
      c.drawCircle(cx, cy, rad, p);
      if(face == 5 && !mini){
        p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(dp(2)); p.setColor(0x8864d2ff);
        c.drawCircle(cx, cy, rad, p); p.setStyle(Paint.Style.FILL);
      }

      p.setStrokeCap(Paint.Cap.ROUND);
      if(face == 2 && !mini){
        // Minimalist dots
        for(int i = 0; i < 12; i++){
          double ang = Math.toRadians(i * 30.0 - 90.0);
          float dr = (i % 3 == 0) ? rad*0.055f : rad*0.028f;
          p.setColor(i % 3 == 0 ? fgCol : 0x668e8e93);
          c.drawCircle((float)(cx + Math.cos(ang)*rad*0.80f), (float)(cy + Math.sin(ang)*rad*0.80f), dr, p);
        }
      } else {
        for(int i = 0; i < (mini ? 12 : 60); i++){
          boolean major = mini ? (i % 3 == 0) : (i % 5 == 0);
          c.save(); c.rotate(i * (mini ? 30f : 6f), cx, cy);
          p.setColor(major ? fgCol : (night ? 0x55ffffff : 0x44000000));
          p.setStrokeWidth(major ? rad*0.045f : rad*0.02f);
          c.drawLine(cx, cy - rad*0.92f, cx, cy - (major ? rad*0.80f : rad*0.86f), p);
          c.restore();
        }
        p.setColor(fgCol); p.setTextAlign(Paint.Align.CENTER);
        p.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD));
        p.setTextSize(mini ? rad*0.30f : rad*0.23f);
        Paint.FontMetrics fm = p.getFontMetrics();
        float textOff = -(fm.ascent + fm.descent) / 2f;
        for(int n = 1; n <= 12; n++){
          if(mini && n % 3 != 0) continue;
          double ang = Math.toRadians(n * 30.0 - 90.0);
          float nr = mini ? rad*0.60f : rad*0.67f;
          c.drawText(String.valueOf(n), (float)(cx + Math.cos(ang)*nr), (float)(cy + Math.sin(ang)*nr) + textOff, p);
        }
      }

      c.save(); c.rotate((hr + mn/60f) * 30f, cx, cy); p.setColor(fgCol); p.setStrokeWidth(rad*0.09f);
      c.drawLine(cx, cy + rad*0.10f, cx, cy - rad*0.44f, p); c.restore();
      c.save(); c.rotate((mn + sec/60f) * 6f, cx, cy); p.setColor(fgCol); p.setStrokeWidth(rad*0.06f);
      c.drawLine(cx, cy + rad*0.14f, cx, cy - rad*0.68f, p); c.restore();
      c.save(); c.rotate(sec * 6f, cx, cy); p.setColor(secCol); p.setStrokeWidth(rad*0.028f);
      c.drawLine(cx, cy + rad*0.18f, cx, cy - rad*0.78f, p); c.restore();

      p.setColor(secCol); c.drawCircle(cx, cy, rad*0.065f, p);
      p.setColor(night ? 0xff1c1c1e : Color.WHITE); c.drawCircle(cx, cy, rad*0.025f, p);
    }
  }

  // ===== FULL-FEATURED PHOTO WIDGET VIEW =====
  // Features: Multi-photo slideshow, interval, tap-to-next, Fill/Fit, Frames (Rounded/Polaroid/Circle), Caption, Filters (None/B&W/Warm/Vintage)

  class PhotoWidgetView extends View {
    final String wid;
    final List<String> files;
    final int scaleMode;   // 0=Fill (Center Crop), 1=Fit
    final int frameStyle;  // 0=Rounded Card, 1=Polaroid, 2=Circle
    final int filterMode;  // 0=None, 1=B&W, 2=Warm, 3=Vintage
    final int intervalSec; // 0=Off, 10, 30, 60, 300
    final String caption;
    int curIdx = 0;
    int elapsedSec = 0;
    Bitmap curBmp;
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);

    PhotoWidgetView(String id){
      super(Main.this);
      wid = id;
      files = getPhotoWidgetFiles(id);
      scaleMode = sp.getInt("pw_scale_" + id, 0);
      frameStyle = sp.getInt("pw_frame_" + id, 0);
      filterMode = sp.getInt("pw_filter_" + id, 0);
      intervalSec = sp.getInt("pw_int_" + id, 30);
      caption = sp.getString("pw_cap_" + id, "");
      curIdx = sp.getInt("pw_idx_" + id, 0);
      if(files.size() > 0) curIdx = curIdx % files.size();
      loadCurrent();
    }

    void loadCurrent(){
      curBmp = null;
      if(files.size() == 0) return;
      try{
        File f = new File(getFilesDir(), files.get(curIdx));
        if(f.exists()) curBmp = BitmapFactory.decodeFile(f.getAbsolutePath());
      }catch(Exception e){}
    }

    void nextPhoto(){
      if(files.size() <= 1) return;
      curIdx = (curIdx + 1) % files.size();
      elapsedSec = 0;
      sp.edit().putInt("pw_idx_" + wid, curIdx).apply();
      loadCurrent();
      invalidate();
    }

    void onTickSecond(){
      if(intervalSec <= 0 || files.size() <= 1) return;
      if(++elapsedSec >= intervalSec) nextPhoto();
    }

    ColorFilter buildFilter(){
      if(filterMode == 1){
        ColorMatrix cm = new ColorMatrix(); cm.setSaturation(0f);
        return new ColorMatrixColorFilter(cm);
      }
      if(filterMode == 2){
        ColorMatrix cm = new ColorMatrix(new float[]{
          1.12f,0,0,0,10, 0,1.03f,0,0,4, 0,0,0.88f,0,0, 0,0,0,1,0
        });
        return new ColorMatrixColorFilter(cm);
      }
      if(filterMode == 3){
        ColorMatrix cm = new ColorMatrix(new float[]{
          0.95f,0.22f,0.08f,0,8, 0.12f,0.88f,0.08f,0,4, 0.08f,0.16f,0.72f,0,12, 0,0,0,1,0
        });
        return new ColorMatrixColorFilter(cm);
      }
      return null;
    }

    protected void onDraw(Canvas c){
      int w = getWidth(), ht = getHeight();
      if(w <= 0 || ht <= 0) return;
      p.setAlpha(255);
      p.setShader(null);
      p.setColorFilter(null);

      if(frameStyle == 1){
        // Polaroid white frame
        p.setColorFilter(null); p.setStyle(Paint.Style.FILL); p.setColor(0xfffafafc);
        c.drawRoundRect(new RectF(0, 0, w, ht), dp(14), dp(14), p);
      }

      float l = frameStyle == 1 ? dp(8) : 0;
      float t = frameStyle == 1 ? dp(8) : 0;
      float r = frameStyle == 1 ? w - dp(8) : w;
      float b = frameStyle == 1 ? ht - dp(28) : ht;

      c.save();
      Path clip = new Path();
      if(frameStyle == 2){
        float rad = Math.min(w, ht) / 2f;
        clip.addCircle(w/2f, ht/2f, rad, Path.Direction.CW);
      } else {
        float cr = frameStyle == 1 ? dp(6) : dp(24);
        clip.addRoundRect(new RectF(l, t, r, b), cr, cr, Path.Direction.CW);
      }
      c.clipPath(clip);

      if(curBmp == null){
        p.setColorFilter(null);
        p.setShader(new LinearGradient(0, 0, w, ht, 0xbb2c3e50, 0xbb4ca1af, Shader.TileMode.CLAMP));
        c.drawRect(l, t, r, b, p); p.setShader(null);
        p.setColor(Color.WHITE); p.setTextAlign(Paint.Align.CENTER);
        p.setTextSize(dp(13)); p.setTypeface(Typeface.DEFAULT_BOLD);
        c.drawText("Tap to Add Photos", (l+r)/2f, (t+b)/2f, p);
      } else {
        float bw = curBmp.getWidth(), bh = curBmp.getHeight();
        float rw = r - l, rh = b - t;
        float k = (scaleMode == 1) ? Math.min(rw / bw, rh / bh) : Math.max(rw / bw, rh / bh);
        if(scaleMode == 1){
          p.setColorFilter(null); p.setColor(0xff14161c); c.drawRect(l, t, r, b, p);
        }
        Matrix m = new Matrix();
        m.setScale(k, k);
        m.postTranslate(l + (rw - bw*k)/2f, t + (rh - bh*k)/2f);
        p.setAlpha(255);
        p.setColorFilter(buildFilter());
        c.drawBitmap(curBmp, m, p);
        p.setColorFilter(null);

        // Caption overlay (inside card for Rounded/Circle)
        if(caption != null && caption.trim().length() > 0 && frameStyle != 1){
          p.setShader(new LinearGradient(0, b - dp(44), 0, b, 0x00000000, 0xaa000000, Shader.TileMode.CLAMP));
          c.drawRect(l, b - dp(44), r, b, p); p.setShader(null);
          p.setColor(Color.WHITE); p.setTextAlign(Paint.Align.LEFT);
          p.setTextSize(dp(12)); p.setTypeface(Typeface.DEFAULT_BOLD);
          c.drawText(caption.trim(), l + dp(12), b - dp(12), p);
        }

        // Multi-photo slideshow indicator dots
        if(files.size() > 1){
          int n = Math.min(files.size(), 6);
          float dotR = dp(2.5f), gap = dp(7);
          float startX = (l+r)/2f - ((n - 1) * gap) / 2f;
          float dy = t + dp(10);
          for(int i = 0; i < n; i++){
            p.setColor(i == (curIdx % n) ? Color.WHITE : 0x66ffffff);
            c.drawCircle(startX + i * gap, dy, dotR, p);
          }
        }
      }
      c.restore();

      // Polaroid bottom caption
      if(frameStyle == 1 && caption != null && caption.trim().length() > 0){
        p.setColor(0xff2c2c2e); p.setTextAlign(Paint.Align.CENTER);
        p.setTextSize(dp(11.5f)); p.setTypeface(Typeface.create(Typeface.SERIF, Typeface.ITALIC));
        c.drawText(caption.trim(), w/2f, ht - dp(9), p);
      }

      // Subtle glass rim
      p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(dp(1)); p.setColor(0x55ffffff);
      if(frameStyle == 2) c.drawCircle(w/2f, ht/2f, Math.min(w, ht)/2f - dp(0.5f), p);
      else c.drawRoundRect(new RectF(0.5f, 0.5f, w - 0.5f, ht - 0.5f), frameStyle == 1 ? dp(14) : dp(24), frameStyle == 1 ? dp(14) : dp(24), p);
      p.setStyle(Paint.Style.FILL);
    }
  }

  List<String> getPhotoWidgetFiles(String wid){
    String raw = sp.getString("pw_files_" + wid, "");
    List<String> out = new ArrayList<String>();
    if(raw == null || raw.length() == 0) return out;
    for(String s : raw.split(",")){
      String t = s.trim();
      if(t.length() > 0 && new File(getFilesDir(), t).exists()) out.add(t);
    }
    return out;
  }

  void addPhotoToWidget(String wid, Uri uri){
    try{
      InputStream in = getContentResolver().openInputStream(uri);
      BitmapFactory.Options o = new BitmapFactory.Options(); o.inSampleSize = 2;
      Bitmap bmp = BitmapFactory.decodeStream(in, null, o);
      if(in != null) in.close();
      if(bmp == null) return;
      String fn = "pw_" + wid.replace(":", "_") + "_" + System.currentTimeMillis() + ".jpg";
      File out = new File(getFilesDir(), fn);
      FileOutputStream fos = new FileOutputStream(out);
      bmp.compress(Bitmap.CompressFormat.JPEG, 88, fos);
      fos.close();
      List<String> files = getPhotoWidgetFiles(wid);
      files.add(fn);
      StringBuilder sb = new StringBuilder();
      for(int i = 0; i < files.size(); i++){ if(i > 0) sb.append(","); sb.append(files.get(i)); }
      sp.edit().putString("pw_files_" + wid, sb.toString()).putInt("pw_idx_" + wid, files.size() - 1).apply();
    }catch(Exception e){
      Toast.makeText(this, "Could not load photo", Toast.LENGTH_SHORT).show();
    }
  }

  void clearPhotoWidgetFiles(String wid){
    for(String fn : getPhotoWidgetFiles(wid)) new File(getFilesDir(), fn).delete();
    sp.edit().remove("pw_files_" + wid).remove("pw_idx_" + wid).apply();
  }

  // ===== AUTHENTIC iOS / macOS MUSIC WIDGET VIEW (4 Styles + Real Album Art) =====
  // Styles: 0=Apple Music Square, 1=Spotify Square, 2=Full-Bleed Art, 3=Wide Glass Player
  static final String[] MUSIC_STYLE_NAMES = {"Apple Music", "Spotify Card", "Full Art", "Wide Player"};

  class MacMusicWidgetView extends View {
    final String wid;
    final int style;
    final boolean darkCard;
    final int glassTint;
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
    RectF playRect = new RectF(), prevRect = new RectF(), nextRect = new RectF();

    MacMusicWidgetView(String id, int st, boolean dark, int tint){
      super(Main.this); wid = id; style = st; darkCard = dark; glassTint = tint;
    }

    // Crisp SF-Symbols-style vector playback icons (zero emojis!)
    void drawPlayVector(Canvas c, float cx, float cy, float sz, int col){
      p.setColor(col); p.setStyle(Paint.Style.FILL);
      Path tri = new Path();
      float r = sz * 0.50f;
      tri.moveTo(cx - r * 0.65f, cy - r * 0.85f);
      tri.lineTo(cx + r * 0.95f, cy);
      tri.lineTo(cx - r * 0.65f, cy + r * 0.85f);
      tri.close();
      c.drawPath(tri, p);
    }

    void drawPauseVector(Canvas c, float cx, float cy, float sz, int col){
      p.setColor(col); p.setStyle(Paint.Style.FILL);
      float bw = sz * 0.24f, bh = sz * 0.82f, gap = sz * 0.14f, rr = bw * 0.45f;
      c.drawRoundRect(new RectF(cx - gap - bw, cy - bh/2f, cx - gap, cy + bh/2f), rr, rr, p);
      c.drawRoundRect(new RectF(cx + gap, cy - bh/2f, cx + gap + bw, cy + bh/2f), rr, rr, p);
    }

    void drawPrevVector(Canvas c, float cx, float cy, float sz, int col){
      p.setColor(col); p.setStyle(Paint.Style.FILL);
      float r = sz * 0.44f;
      // Left vertical bar
      float bw = sz * 0.13f;
      c.drawRoundRect(new RectF(cx - r*1.15f, cy - r*0.72f, cx - r*1.15f + bw, cy + r*0.72f), bw/2f, bw/2f, p);
      // Two left-pointing triangles
      Path t1 = new Path();
      t1.moveTo(cx - r*0.95f, cy); t1.lineTo(cx - r*0.02f, cy - r*0.68f); t1.lineTo(cx - r*0.02f, cy + r*0.68f); t1.close();
      c.drawPath(t1, p);
      Path t2 = new Path();
      t2.moveTo(cx - r*0.05f, cy); t2.lineTo(cx + r*0.92f, cy - r*0.68f); t2.lineTo(cx + r*0.92f, cy + r*0.68f); t2.close();
      c.drawPath(t2, p);
    }

    void drawNextVector(Canvas c, float cx, float cy, float sz, int col){
      p.setColor(col); p.setStyle(Paint.Style.FILL);
      float r = sz * 0.44f;
      float bw = sz * 0.13f;
      c.drawRoundRect(new RectF(cx + r*1.15f - bw, cy - r*0.72f, cx + r*1.15f, cy + r*0.72f), bw/2f, bw/2f, p);
      Path t1 = new Path();
      t1.moveTo(cx + r*0.95f, cy); t1.lineTo(cx + r*0.02f, cy - r*0.68f); t1.lineTo(cx + r*0.02f, cy + r*0.68f); t1.close();
      c.drawPath(t1, p);
      Path t2 = new Path();
      t2.moveTo(cx + r*0.05f, cy); t2.lineTo(cx - r*0.92f, cy - r*0.68f); t2.lineTo(cx - r*0.92f, cy + r*0.68f); t2.close();
      c.drawPath(t2, p);
    }

    void drawAirplayGlyph(Canvas c, float cx, float cy, float r, int col){
      p.setColor(col); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(r*0.16f); p.setStrokeCap(Paint.Cap.ROUND);
      c.drawArc(new RectF(cx-r, cy-r, cx+r, cy+r), 135, 270, false, p);
      c.drawArc(new RectF(cx-r*0.62f, cy-r*0.62f, cx+r*0.62f, cy+r*0.62f), 135, 270, false, p);
      p.setStyle(Paint.Style.FILL);
      Path tri = new Path();
      tri.moveTo(cx, cy + r*0.18f); tri.lineTo(cx - r*0.42f, cy + r*0.92f); tri.lineTo(cx + r*0.42f, cy + r*0.92f); tri.close();
      c.drawPath(tri, p);
    }

    void drawRoundedBitmap(Canvas c, Bitmap bmp, RectF dst, float rad){
      c.save();
      Path clip = new Path(); clip.addRoundRect(dst, rad, rad, Path.Direction.CW);
      c.clipPath(clip);
      float bw = bmp.getWidth(), bh = bmp.getHeight();
      float k = Math.max(dst.width() / bw, dst.height() / bh);
      Matrix m = new Matrix(); m.setScale(k, k);
      m.postTranslate(dst.left + (dst.width() - bw*k)/2f, dst.top + (dst.height() - bh*k)/2f);
      p.setAlpha(255); p.setShader(null); p.setColorFilter(null);
      c.drawBitmap(bmp, m, p);
      c.restore();
    }

    void drawPillPlayButton(Canvas c, RectF rect, int bgCol, int fgCol){
      p.setStyle(Paint.Style.FILL); p.setColor(bgCol);
      c.drawRoundRect(rect, rect.height()/2f, rect.height()/2f, p);
      float iconX = rect.left + dp(20);
      float cy = rect.centerY();
      if(mediaPlaying) drawPauseVector(c, iconX, cy, dp(11), fgCol);
      else drawPlayVector(c, iconX, cy, dp(11), fgCol);
      p.setColor(fgCol); p.setTextAlign(Paint.Align.LEFT); p.setTextSize(dp(12)); p.setTypeface(Typeface.DEFAULT_BOLD);
      Paint.FontMetrics fm = p.getFontMetrics();
      c.drawText(mediaPlaying ? "Pause" : "Play", iconX + dp(12), cy - (fm.ascent + fm.descent)/2f, p);
    }

    protected void onDraw(Canvas c){
      int w = getWidth(), ht = getHeight();
      if(w <= 0 || ht <= 0) return;
      p.setAlpha(255); p.setShader(null); p.setColorFilter(null);
      playRect.setEmpty(); prevRect.setEmpty(); nextRect.setEmpty();

      Bitmap art = mediaArt != null ? mediaArt : musicArtBitmap(dp(80));
      String title = mediaTitle.length() > 0 ? mediaTitle : (hasMediaListenerAccess() ? "Not Playing" : "Tap to Sync Music");
      String artist = mediaArtist.length() > 0 ? mediaArtist : (hasMediaListenerAccess() ? "Open Music App" : "Grant Media Access");

      float cr = dp(24);
      RectF card = new RectF(1, 1, w - 1, ht - 1);

      // Style 2: Full-Bleed Artwork
      if(style == 2){
        drawRoundedBitmap(c, art, card, cr);
        p.setShader(new LinearGradient(0, ht*0.35f, 0, ht, 0x00000000, 0xd8000000, Shader.TileMode.CLAMP));
        c.save(); Path cl = new Path(); cl.addRoundRect(card, cr, cr, Path.Direction.CW); c.clipPath(cl);
        c.drawRect(card, p); c.restore(); p.setShader(null);

        drawAirplayGlyph(c, w - dp(22), dp(22), dp(9), 0xddffffff);

        p.setColor(Color.WHITE); p.setTextAlign(Paint.Align.LEFT);
        p.setTypeface(Typeface.DEFAULT_BOLD); p.setTextSize(dp(14.5f));
        String tClip = TextUtils.ellipsize(title, new TextPaint(p), w - dp(28), TextUtils.TruncateAt.END).toString();
        c.drawText(tClip, dp(14), ht - dp(46), p);

        float pillW = dp(86), pillH = dp(28);
        playRect.set(dp(14), ht - dp(38), dp(14) + pillW, ht - dp(38) + pillH);
        drawPillPlayButton(c, playRect, 0x55ffffff, Color.WHITE);

        p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(dp(1)); p.setColor(0x55ffffff);
        c.drawRoundRect(card, cr, cr, p); p.setStyle(Paint.Style.FILL);
        return;
      }

      // Glass background for Styles 0, 1, 3 (Liquid Glass or Frosted Glass)
      if(isLiquidGlass()){
        drawLiquidGlassSurface(c, this, card, cr, glassTint, false);
      } else {
        if(blur != null && wall != null){
          int[] a = new int[2], o = new int[2]; getLocationInWindow(a); root.getLocationInWindow(o);
          BitmapShader s = new BitmapShader(blur, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP);
          Matrix m = new Matrix();
          m.setScale((float)wall.getWidth()/blur.getWidth(), (float)wall.getHeight()/blur.getHeight());
          m.postTranslate(o[0]-a[0], o[1]-a[1]); s.setLocalMatrix(m); p.setShader(s);
          c.drawRoundRect(card, cr, cr, p); p.setShader(null);
        }
        p.setColor(glassTint); c.drawRoundRect(card, cr, cr, p);
      }

      int fg = darkCard ? Color.WHITE : 0xff1d1d1f;
      int subCol = darkCard ? 0xbbffffff : 0x881d1d1f;

      // Style 0: Apple Music Square
      if(style == 0){
        float artS = Math.min(w, ht) * 0.42f;
        drawRoundedBitmap(c, art, new RectF(dp(14), dp(14), dp(14) + artS, dp(14) + artS), dp(12));
        drawAirplayGlyph(c, w - dp(22), dp(22), dp(8.5f), subCol);

        float textY = dp(14) + artS + dp(20);
        p.setColor(fg); p.setTextAlign(Paint.Align.LEFT); p.setTypeface(Typeface.DEFAULT_BOLD); p.setTextSize(dp(14));
        String tClip = TextUtils.ellipsize(title, new TextPaint(p), w - dp(28), TextUtils.TruncateAt.END).toString();
        c.drawText(tClip, dp(14), textY, p);

        p.setColor(subCol); p.setTypeface(Typeface.DEFAULT); p.setTextSize(dp(12));
        String aClip = TextUtils.ellipsize(artist, new TextPaint(p), w - dp(28), TextUtils.TruncateAt.END).toString();
        c.drawText(aClip, dp(14), textY + dp(16), p);

        float pillW = Math.min(w - dp(28), dp(104)), pillH = dp(28);
        playRect.set(dp(14), ht - dp(14) - pillH, dp(14) + pillW, ht - dp(14));
        drawPillPlayButton(c, playRect, darkCard ? 0x33ffffff : 0x22000000, fg);
      }
      // Style 1: Spotify Square
      else if(style == 1){
        float artS = Math.min(w * 0.56f, ht * 0.52f);
        drawRoundedBitmap(c, art, new RectF(dp(14), dp(14), dp(14) + artS, dp(14) + artS), dp(12));
        drawAirplayGlyph(c, w - dp(22), dp(22), dp(8.5f), subCol);

        float btnD = dp(38);
        playRect.set(w - dp(14) - btnD, ht - dp(14) - btnD, w - dp(14), ht - dp(14));
        p.setColor(Color.WHITE); c.drawCircle(playRect.centerX(), playRect.centerY(), btnD/2f, p);
        if(mediaPlaying) drawPauseVector(c, playRect.centerX(), playRect.centerY(), dp(14), 0xff1d1d1f);
        else drawPlayVector(c, playRect.centerX() + dp(1), playRect.centerY(), dp(14), 0xff1d1d1f);

        float maxTW = Math.max(dp(40), playRect.left - dp(20));
        p.setColor(fg); p.setTextAlign(Paint.Align.LEFT); p.setTypeface(Typeface.DEFAULT_BOLD); p.setTextSize(dp(13.5f));
        String tClip = TextUtils.ellipsize(title, new TextPaint(p), maxTW, TextUtils.TruncateAt.END).toString();
        c.drawText(tClip, dp(14), ht - dp(32), p);
        p.setColor(subCol); p.setTypeface(Typeface.DEFAULT); p.setTextSize(dp(11.5f));
        String aClip = TextUtils.ellipsize(artist, new TextPaint(p), maxTW, TextUtils.TruncateAt.END).toString();
        c.drawText(aClip, dp(14), ht - dp(16), p);
      }
      // Style 3: Wide Glass Player
      else {
        float artS = Math.min(dp(56), ht * 0.48f);
        drawRoundedBitmap(c, art, new RectF(dp(14), dp(12), dp(14) + artS, dp(12) + artS), dp(12));
        float tx = dp(14) + artS + dp(12);
        float maxTW = Math.max(dp(50), w - tx - dp(14));
        p.setColor(fg); p.setTextAlign(Paint.Align.LEFT); p.setTypeface(Typeface.DEFAULT_BOLD); p.setTextSize(dp(14));
        c.drawText(TextUtils.ellipsize(title, new TextPaint(p), maxTW, TextUtils.TruncateAt.END).toString(), tx, dp(12) + artS*0.42f, p);
        p.setColor(subCol); p.setTypeface(Typeface.DEFAULT); p.setTextSize(dp(12));
        c.drawText(TextUtils.ellipsize(artist, new TextPaint(p), maxTW, TextUtils.TruncateAt.END).toString(), tx, dp(12) + artS*0.78f, p);

        float barY = dp(12) + artS + dp(12);
        float barW = w - dp(28);
        p.setColor(darkCard ? 0x33ffffff : 0x22000000);
        c.drawRoundRect(new RectF(dp(14), barY, dp(14) + barW, barY + dp(4)), dp(2), dp(2), p);
        float frac = mediaDur > 0 ? Math.max(0f, Math.min(1f, (float)mediaPos / mediaDur)) : 0f;
        p.setColor(fg);
        c.drawRoundRect(new RectF(dp(14), barY, dp(14) + barW * frac, barY + dp(4)), dp(2), dp(2), p);

        float btnY = barY + dp(10);
        float btnH = Math.max(dp(28), ht - btnY - dp(10));
        float btnW = (w - dp(44)) / 3f;
        prevRect.set(dp(14), btnY, dp(14) + btnW, btnY + btnH);
        playRect.set(dp(22) + btnW, btnY, dp(22) + btnW*2f, btnY + btnH);
        nextRect.set(dp(30) + btnW*2f, btnY, dp(30) + btnW*3f, btnY + btnH);
        RectF[] rs = {prevRect, playRect, nextRect};
        for(int i = 0; i < 3; i++){
          p.setStyle(Paint.Style.FILL);
          p.setColor(darkCard ? (i == 1 ? 0x33ffffff : 0x1affffff) : (i == 1 ? 0x22000000 : 0x12000000));
          c.drawRoundRect(rs[i], dp(12), dp(12), p);
        }
        drawPrevVector(c, prevRect.centerX(), prevRect.centerY(), dp(15), fg);
        if(mediaPlaying) drawPauseVector(c, playRect.centerX(), playRect.centerY(), dp(16), fg);
        else drawPlayVector(c, playRect.centerX() + dp(1), playRect.centerY(), dp(16), fg);
        drawNextVector(c, nextRect.centerX(), nextRect.centerY(), dp(15), fg);
      }

      p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(dp(1)); p.setColor(0x55ffffff);
      c.drawRoundRect(card, cr, cr, p); p.setStyle(Paint.Style.FILL);
    }

    boolean hit(RectF r, float x, float y){
      if(r.isEmpty()) return false;
      float pad = dp(8);
      return x >= r.left - pad && x <= r.right + pad && y >= r.top - pad && y <= r.bottom + pad;
    }

    boolean handleTap(float x, float y){
      if(!hasMediaListenerAccess()){
        Toast.makeText(Main.this, "Enable 'Mac Media Sync' for live album art & song info", Toast.LENGTH_LONG).show();
        go(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS));
        return true;
      }
      if(hit(playRect, x, y)){
        mediaTogglePlayPause();
        h.postDelayed(new Runnable(){ public void run(){ pollMediaState(); invalidate(); }}, 180);
        return true;
      }
      if(hit(prevRect, x, y)){
        mediaPrev();
        h.postDelayed(new Runnable(){ public void run(){ pollMediaState(); invalidate(); }}, 220);
        return true;
      }
      if(hit(nextRect, x, y)){
        mediaNext();
        h.postDelayed(new Runnable(){ public void run(){ pollMediaState(); invalidate(); }}, 220);
        return true;
      }
      openMusicApp();
      return true;
    }
  }

  class MacCalendarView extends View {
    boolean darkCard;
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    MacCalendarView(boolean dark){ super(Main.this); darkCard = dark; }
    protected void onDraw(Canvas c){
      int w = getWidth(), ht = getHeight();
      float padX = w * 0.08f, padTop = ht * 0.14f;
      Calendar cal = Calendar.getInstance();
      int today = cal.get(Calendar.DAY_OF_MONTH);
      String monthName = new SimpleDateFormat("MMMM", Locale.US).format(cal.getTime()).toUpperCase(Locale.US);
      p.setTextAlign(Paint.Align.LEFT); p.setColor(0xffff3b30);
      p.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD));
      p.setTextSize(Math.min(w, ht) * 0.09f);
      c.drawText(monthName, padX, padTop, p);
      String[] dows = {"S","M","T","W","T","F","S"};
      float colW = (w - padX*2f) / 7f, rowStart = ht * 0.27f;
      p.setTextAlign(Paint.Align.CENTER); p.setTextSize(Math.min(w, ht) * 0.072f);
      p.setColor(darkCard ? 0x99ffffff : 0x881d1d1f);
      for(int i = 0; i < 7; i++) c.drawText(dows[i], padX + colW*(i + 0.5f), rowStart, p);
      cal.set(Calendar.DAY_OF_MONTH, 1);
      int firstCol = cal.get(Calendar.DAY_OF_WEEK) - 1, maxDay = cal.getActualMaximum(Calendar.DAY_OF_MONTH);
      float gridTop = ht * 0.39f, rowH = (ht - gridTop - ht*0.07f) / 5.5f;
      p.setTextSize(Math.min(w, ht) * 0.078f);
      Paint.FontMetrics fm = p.getFontMetrics(); float yOff = -(fm.ascent + fm.descent) / 2f;
      int col = firstCol, row = 0;
      for(int d = 1; d <= maxDay; d++){
        float cx = padX + colW*(col + 0.5f), cy = gridTop + rowH*row;
        if(d == today){
          p.setColor(0xffff3b30); c.drawCircle(cx, cy, Math.min(colW, rowH)*0.48f, p);
          p.setColor(Color.WHITE); p.setTypeface(Typeface.DEFAULT_BOLD);
        } else {
          boolean weekend = (col == 0 || col == 6);
          p.setColor(darkCard ? (weekend ? 0x88ffffff : 0xeeffffff) : (weekend ? 0x771d1d1f : 0xff1d1d1f));
          p.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL));
        }
        c.drawText(String.valueOf(d), cx, cy + yOff, p);
        if(++col == 7){ col = 0; row++; }
      }
    }
  }

  class MacBatteryRingView extends View {
    int pct; boolean darkCard;
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    MacBatteryRingView(int level, boolean dark){ super(Main.this); pct = level; darkCard = dark; }
    protected void onDraw(Canvas c){
      int w = getWidth(), ht = getHeight();
      float cx = w/2f, cy = ht/2f, rad = Math.min(w, ht) * 0.36f, sw = rad * 0.22f;
      RectF oval = new RectF(cx - rad, cy - rad, cx + rad, cy + rad);
      p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(sw); p.setColor(darkCard ? 0x28ffffff : 0x22000000);
      c.drawCircle(cx, cy, rad, p);
      int ringCol = pct <= 20 ? 0xffff453a : (pct <= 40 ? 0xffffd60a : 0xff30d158);
      p.setColor(ringCol); p.setStrokeCap(Paint.Cap.ROUND); c.drawArc(oval, -90, 360f * pct / 100f, false, p);
      p.setStyle(Paint.Style.FILL); p.setColor(darkCard ? Color.WHITE : 0xff1d1d1f);
      p.setTextAlign(Paint.Align.CENTER); p.setTypeface(Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD));
      p.setTextSize(rad * 0.56f); Paint.FontMetrics fm = p.getFontMetrics();
      c.drawText(pct + "%", cx, cy - (fm.ascent + fm.descent)/2f, p);
    }
  }

  class ResizeGripView extends View {
    boolean darkCard;
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    ResizeGripView(boolean dark){ super(Main.this); darkCard = dark; }
    protected void onDraw(Canvas c){
      float w = getWidth(), ht = getHeight();
      p.setStyle(Paint.Style.STROKE); p.setStrokeCap(Paint.Cap.ROUND); p.setStrokeWidth(dp(2));
      p.setColor(darkCard ? 0x66ffffff : 0x551d1d1f);
      c.drawArc(new RectF(w*0.18f, ht*0.18f, w*0.80f, ht*0.80f), 12, 66, false, p);
    }
  }

  // ===== PRESS-AND-HOLD DRAGGABLE WIDGET CONTAINER =====

  class WidgetBox extends FrameLayout {
    final String wid, ori;
    final View contentView;
    final int appWidgetId;
    final Runnable onTapAction, onLongMenuAction;
    final int topLimit, botLimit;
    float downRawX, downRawY;
    int startL, startT;
    boolean dragUnlocked = false, dragged = false, holdTimerActive = false;

    final Runnable unlockTask = new Runnable(){
      public void run(){
        holdTimerActive = false; dragUnlocked = true;
        performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
        bringToFront();
        animate().scaleX(1.035f).scaleY(1.035f).alpha(0.92f).setDuration(120).start();
      }
    };

    WidgetBox(String id, String orientation, View content, int awId, Runnable onTap, Runnable onLongMenu){
      super(Main.this);
      wid = id; ori = orientation; contentView = content; appWidgetId = awId;
      onTapAction = onTap; onLongMenuAction = onLongMenu;
      topLimit = dp(34); botLimit = root.getHeight() - getNavInset() - dp(86);
    }

    public boolean onInterceptTouchEvent(MotionEvent e){
      if(appWidgetId < 0) return false;
      int act = e.getAction();
      if(act == MotionEvent.ACTION_DOWN){
        if(e.getX() > getWidth() - dp(32) && e.getY() > getHeight() - dp(32)) return false;
        downRawX = e.getRawX(); downRawY = e.getRawY();
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams)getLayoutParams();
        startL = lp.leftMargin; startT = lp.topMargin;
        dragUnlocked = false; dragged = false; holdTimerActive = true;
        h.postDelayed(unlockTask, 350);
        return false;
      } else if(act == MotionEvent.ACTION_MOVE){
        if(dragUnlocked) return true;
        if(holdTimerActive && (Math.abs(e.getRawX() - downRawX) > dp(10) || Math.abs(e.getRawY() - downRawY) > dp(10))){
          holdTimerActive = false; h.removeCallbacks(unlockTask);
        }
        return false;
      } else if(act == MotionEvent.ACTION_UP || act == MotionEvent.ACTION_CANCEL){
        holdTimerActive = false; h.removeCallbacks(unlockTask);
        if(dragUnlocked){ finishDrag(); return true; }
        return false;
      }
      return false;
    }

    public boolean onTouchEvent(MotionEvent e){
      int act = e.getAction();
      if(act == MotionEvent.ACTION_DOWN){
        downRawX = e.getRawX(); downRawY = e.getRawY();
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams)getLayoutParams();
        startL = lp.leftMargin; startT = lp.topMargin;
        dragUnlocked = false; dragged = false; holdTimerActive = true;
        h.postDelayed(unlockTask, 350);
        return true;
      } else if(act == MotionEvent.ACTION_MOVE){
        float dx = e.getRawX() - downRawX, dy = e.getRawY() - downRawY;
        if(!dragUnlocked){
          if(holdTimerActive && (Math.abs(dx) > dp(10) || Math.abs(dy) > dp(10))){
            holdTimerActive = false; h.removeCallbacks(unlockTask);
          }
          return true;
        }
        if(Math.abs(dx) > dp(5) || Math.abs(dy) > dp(5)) dragged = true;
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams)getLayoutParams();
        int nx = Math.max(dp(4), Math.min(root.getWidth() - lp.width - dp(4), (int)(startL + dx)));
        int ny = Math.max(topLimit, Math.min(Math.max(topLimit, botLimit - lp.height), (int)(startT + dy)));
        lp.leftMargin = nx; lp.topMargin = ny;
        setLayoutParams(lp); contentView.invalidate();
        return true;
      } else if(act == MotionEvent.ACTION_UP || act == MotionEvent.ACTION_CANCEL){
        holdTimerActive = false; h.removeCallbacks(unlockTask);
        if(dragUnlocked){
          finishDrag();
        } else if(act == MotionEvent.ACTION_UP){
          if(Math.abs(e.getRawX() - downRawX) < dp(10) && Math.abs(e.getRawY() - downRawY) < dp(10)){
            if(contentView instanceof MacMusicWidgetView){
              ((MacMusicWidgetView)contentView).handleTap(e.getX(), e.getY());
            } else if(onTapAction != null){
              onTapAction.run();
            }
          }
        }
        return true;
      }
      return super.onTouchEvent(e);
    }

    void finishDrag(){
      animate().cancel();
      setScaleX(1f); setScaleY(1f); setAlpha(1f);
      FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams)getLayoutParams();
      if(dragged){
        sp.edit().putInt("wx_" + ori + wid, lp.leftMargin).putInt("wy_" + ori + wid, lp.topMargin).apply();
      } else if(onLongMenuAction != null){
        onLongMenuAction.run();
      }
      dragUnlocked = false; dragged = false;
    }
  }

  // ===== SHARED HELPERS =====

  TextView text(String s, float size){
    TextView v = new TextView(this); v.setText(s); v.setTextSize(size); v.setTextColor(Color.WHITE);
    v.setShadowLayer(3, 0, 1, 0x66000000); return v;
  }

  TextView uiText(String s, float size, boolean dark){
    TextView v = new TextView(this); v.setText(s); v.setTextSize(size);
    v.setTextColor(dark ? 0xfff5f5f7 : 0xff1d1d1f); return v;
  }

  int sheetTint(){ return isDarkUi() ? 0xe81c1e26 : 0xecf5f6fa; }
  int sheetStroke(){ return isDarkUi() ? 0x38ffffff : 0x77ffffff; }

  int widgetThemeFor(String wid){ return sp.getInt("w_th_" + wid, sp.getInt("w_theme", 0)); }
  boolean widgetIsDarkFor(String wid){ int t = widgetThemeFor(wid); return t == 1 || t == 2; }
  int widgetTintFor(String wid){
    int t = widgetThemeFor(wid);
    if(t == 1) return 0xc8161820;
    if(t == 2) return 0x26ffffff;
    return 0xe2f7f8fc;
  }

  void build(){
    pad = null; cc = null; spot = null; modal = null;
    root = new FrameLayout(this); setContentView(root);
    root.addOnLayoutChangeListener(new View.OnLayoutChangeListener(){
      public void onLayoutChange(View v, int l, int t, int r, int b, int ol, int ot, int or, int ob){
        if(r-l != or-ol || b-t != ob-ot) root.post(new Runnable(){ public void run(){ pad = null; layoutDesk(); }});
      }});
  }

  void layoutDesk(){
    root.removeAllViews(); pad = null; cc = null; spot = null; modal = null;
    liveViews.clear(); photoViews.clear(); musicViews.clear();
    int w = root.getWidth(), ht = root.getHeight(); if(w == 0 || ht == 0) return;
    makeWall(w, ht);
    final boolean land = w > ht;

    ImageView bg = new ImageView(this); bg.setImageBitmap(wall); root.addView(bg, -1, -1);
    bg.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ closeAllOverlays(); }});
    bg.setOnLongClickListener(new View.OnLongClickListener(){
      public boolean onLongClick(View v){ desktopContextMenu(v); return true; }
    });
    // Swipe down in middle of home screen -> opens Nothing OS / Android Control Center!
    // Swipe up -> opens Applications!
    bg.setOnTouchListener(new View.OnTouchListener(){
      public boolean onTouch(View v, MotionEvent e){
        if(e.getAction() == MotionEvent.ACTION_DOWN){
          touchDownX = e.getRawX(); touchDownY = e.getRawY();
        } else if(e.getAction() == MotionEvent.ACTION_UP){
          float dy = e.getRawY() - touchDownY;
          float dx = Math.abs(e.getRawX() - touchDownX);
          if(Math.abs(dy) > dp(60) && dx < dp(85)){
            if(dy > 0){
              // Swipe down on right half opens Quick Settings / Control Center, left half opens Notifications
              expandSystemControlCenter(touchDownX >= root.getWidth() * 0.45f);
            } else {
              openPad();
            }
            return true;
          }
        }
        return false;
      }
    });

    // ===== 1. AUTHENTIC macOS TOP MENU BAR =====
    Glass top = new Glass(0);
    top.bottomLineOnly = true; top.tint = 0x380b1220;
    top.setPadding(dp(12), 0, dp(12), 0); top.setGravity(Gravity.CENTER_VERTICAL);

    LinearLayout left = new LinearLayout(this); left.setGravity(Gravity.CENTER_VERTICAL);
    ImageView apple = new ImageView(this);
    apple.setImageBitmap(appleLogo(dp(16))); apple.setPadding(dp(4), dp(4), dp(10), dp(4));
    apple.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ menu(0, v); }});
    left.addView(apple, new LinearLayout.LayoutParams(dp(28), dp(24)));

    String[] names = {"Finder", "File", "Edit", "View", "Go", "Window", "Help"};
    int showCount = land ? 7 : 2;
    for(int k = 0; k < showCount; k++){
      final int id = k;
      TextView m = text(names[k], 12.5f); m.setPadding(dp(2), dp(3), dp(land ? 10 : 8), dp(3));
      if(k == 0) m.setTypeface(Typeface.DEFAULT_BOLD);
      m.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ menu(id, v); }});
      left.addView(m);
    }
    top.addView(left, new LinearLayout.LayoutParams(0, -2, 1));

    // In Portrait mode, leave center camera punch-hole area completely empty
    if(!land){
      View camGap = new View(this);
      top.addView(camGap, new LinearLayout.LayoutParams(dp(56), dp(1)));
    }

    LinearLayout right = new LinearLayout(this); right.setGravity(Gravity.CENTER_VERTICAL);
    batIconView = new ImageView(this); batIconView.setPadding(dp(3), dp(4), dp(5), dp(4));
    batIconView.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ control(); }});
    right.addView(batIconView, new LinearLayout.LayoutParams(dp(28), dp(22)));

    if(land){
      ImageView wifiIv = new ImageView(this); wifiIv.setImageBitmap(wifiBarIcon(dp(16), Color.WHITE));
      wifiIv.setPadding(dp(4), dp(4), dp(6), dp(4));
      wifiIv.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ go(new Intent(Settings.ACTION_WIFI_SETTINGS)); }});
      right.addView(wifiIv, new LinearLayout.LayoutParams(dp(24), dp(22)));
    }

    ImageView spotIv = new ImageView(this); spotIv.setImageBitmap(searchBarIcon(dp(14)));
    spotIv.setPadding(dp(3), dp(4), dp(5), dp(4));
    spotIv.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ openSpotlight(); }});
    right.addView(spotIv, new LinearLayout.LayoutParams(dp(22), dp(22)));

    ImageView ccIv = new ImageView(this); ccIv.setImageBitmap(controlCenterBarIcon(dp(15)));
    ccIv.setPadding(dp(3), dp(4), dp(6), dp(4));
    ccIv.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ control(); }});
    right.addView(ccIv, new LinearLayout.LayoutParams(dp(24), dp(22)));

    barDate = text("", 12f);
    barDate.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ openWidgetGallery(); }});
    right.addView(barDate);

    top.addView(right);
    root.addView(top, new FrameLayout.LayoutParams(-1, dp(28), Gravity.TOP));

    // ===== 2. MULTI-INSTANCE WIDGETS =====
    if(!sp.getBoolean("hide", false)){
      buildAllWidgets(w, ht, land);
    }

    // ===== 3. macOS FROSTED DOCK =====
    Glass dock = new Glass(24);
    dock.tint = 0x36ffffff; dock.strokeColor = 0x66ffffff;
    dock.setPadding(dp(8), dp(7), dp(8), dp(7));
    LinearLayout row = new LinearLayout(this); row.setGravity(Gravity.CENTER_VERTICAL);

    int count = 0;
    Set<String> have = sp.getStringSet("dock", null);
    if(have == null) have = new HashSet<String>(defaults());
    for(ResolveInfo r : apps) if(have.contains(key(r)) && !isAppHidden(key(r))) count++;
    int wdp = (int)(w / getResources().getDisplayMetrics().density);
    ds = land ? Math.max(40, Math.min(46, (wdp-48)/(Math.max(1, count)+2) - 8)) : 50;

    ImageView grid = new ImageView(this); grid.setImageBitmap(gridIcon());
    grid.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ bounce(v); openPad(); }});
    LinearLayout.LayoutParams g = new LinearLayout.LayoutParams(dp(ds), dp(ds)); g.setMargins(dp(5), 0, dp(5), 0);
    row.addView(grid, g);

    Set<String> saved = sp.getStringSet("dock", null);
    for(ResolveInfo r : apps){
      if(isAppHidden(key(r))) continue;
      boolean in = saved == null ? defaults().contains(key(r)) : saved.contains(key(r));
      if(!in) continue;
      row.addView(cell(r, false), dp(ds + 10), dp(ds + 6));
    }

    View line = new View(this); line.setBackgroundColor(0x66ffffff);
    LinearLayout.LayoutParams ll = new LinearLayout.LayoutParams(dp(1), dp(ds - 10));
    ll.setMargins(dp(6), dp(4), dp(6), dp(4)); row.addView(line, ll);

    ImageView dl2 = new ImageView(this); dl2.setImageBitmap(downloadsIcon());
    dl2.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ bounce(v); go(new Intent(DownloadManager.ACTION_VIEW_DOWNLOADS)); }});
    LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(dp(ds), dp(ds)); dlp.setMargins(dp(5), 0, dp(5), 0);
    row.addView(dl2, dlp);

    HorizontalScrollView sc = new HorizontalScrollView(this);
    sc.setHorizontalScrollBarEnabled(false); sc.setOverScrollMode(View.OVER_SCROLL_NEVER);
    sc.addView(row); dock.addView(sc);

    int bottomSafe = getNavInset() + dp(10);
    FrameLayout.LayoutParams dl = new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
    dl.setMargins(dp(10), 0, dp(10), bottomSafe);
    root.addView(dock, dl);

    pollMediaState();

    time();
  }

  // ===== MULTI-INSTANCE WIDGET BUILDER =====

  void addWidgetCard(final String wid, final String type, final View content, final int appWidgetId, final AppWidgetHostView hostView,
                     boolean darkGrip, int defX, int defY, int defW, int defH, final Runnable onTap){
    final String ori = isLand() ? "l_" : "p_";
    final String otherOri = isLand() ? "p_" : "l_";
    final int minW = dp(104), minH = dp(86);
    final int maxW = root.getWidth() - dp(12);
    final int topLimit = dp(34);
    final int botLimit = root.getHeight() - getNavInset() - dp(86);
    final int availH = Math.max(minH, botLimit - topLimit);

    int targetW = defW, targetH = defH;
    if(sp.contains("ww_" + ori + wid) && sp.contains("wh_" + ori + wid)){
      targetW = sp.getInt("ww_" + ori + wid, defW);
      targetH = sp.getInt("wh_" + ori + wid, defH);
    } else if(sp.contains("ww_" + otherOri + wid) && sp.contains("wh_" + otherOri + wid)){
      // Sync size & aspect ratio from the other orientation, scaled cleanly to fit
      int ow = sp.getInt("ww_" + otherOri + wid, defW);
      int oh = sp.getInt("wh_" + otherOri + wid, defH);
      float scale = 1.0f;
      if(ow > maxW * 0.92f) scale = Math.min(scale, (maxW * 0.92f) / ow);
      if(oh > availH * 0.85f) scale = Math.min(scale, (availH * 0.85f) / oh);
      targetW = (int)(ow * scale);
      targetH = (int)(oh * scale);
    }

    int curW = Math.max(minW, Math.min(maxW, targetW));
    int curH = Math.max(minH, Math.min(availH, targetH));

    int targetX = defX, targetY = defY;
    if(sp.contains("wx_" + ori + wid) && sp.contains("wy_" + ori + wid)){
      targetX = sp.getInt("wx_" + ori + wid, defX);
      targetY = sp.getInt("wy_" + ori + wid, defY);
    } else if(isLand()){
      // Auto-place non-overlapping in Landscape: if Clock/Cal occupy left, put extra widgets cleanly to the right
      int rightColX = dp(18) + dp(136) * 2 + dp(24);
      if(!"clock".equals(type) && !"cal".equals(type) && rightColX + curW <= root.getWidth() - dp(8)){
        targetX = rightColX;
        targetY = topLimit + dp(6);
      }
    }

    int curX = Math.max(dp(4), Math.min(root.getWidth() - curW - dp(4), targetX));
    int curY = Math.max(topLimit, Math.min(Math.max(topLimit, botLimit - curH), targetY));

    Runnable longMenu = new Runnable(){
      public void run(){
        if(appWidgetId >= 0){
          showMacPopover(
            "App Widget",
            new String[]{"Add Another App Widget...","Open Widget Gallery...","Remove This Widget"},
            new int[]{2},
            new Runnable[]{
              new Runnable(){ public void run(){ openAppWidgetPicker(); }},
              new Runnable(){ public void run(){ openWidgetGallery(); }},
              new Runnable(){ public void run(){ removeAppWidget(appWidgetId); }}
            },
            Gravity.CENTER, 0, 0
          );
        } else {
          showMacPopover(
            widgetTypeName(type),
            new String[]{"Widget Settings...","Add Another " + widgetTypeName(type),"Open Widget Gallery...","Remove Widget"},
            new int[]{3},
            new Runnable[]{
              new Runnable(){ public void run(){ openSingleWidgetSettings(wid, type); }},
              new Runnable(){ public void run(){ addWidgetInstance(type); layoutDesk(); }},
              new Runnable(){ public void run(){ openWidgetGallery(); }},
              new Runnable(){ public void run(){ removeWidgetInstance(wid); }}
            },
            Gravity.CENTER, 0, 0
          );
        }
      }
    };

    final WidgetBox box = new WidgetBox(wid, ori, content, appWidgetId, onTap, longMenu);
    box.addView(content, new FrameLayout.LayoutParams(-1, -1));

    final ResizeGripView grip = new ResizeGripView(darkGrip);
    FrameLayout.LayoutParams glp = new FrameLayout.LayoutParams(dp(28), dp(28), Gravity.BOTTOM | Gravity.RIGHT);
    box.addView(grip, glp);

    final FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(curW, curH, Gravity.TOP | Gravity.LEFT);
    lp.leftMargin = curX; lp.topMargin = curY;

    grip.setOnTouchListener(new View.OnTouchListener(){
      float startRawX, startRawY; int startW, startH; boolean resizeUnlocked = false;
      final Runnable unlockResize = new Runnable(){
        public void run(){
          resizeUnlocked = true; grip.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS);
          box.bringToFront(); box.animate().alpha(0.92f).setDuration(100).start();
        }
      };
      public boolean onTouch(View v, MotionEvent e){
        int act = e.getAction();
        if(act == MotionEvent.ACTION_DOWN){
          v.getParent().requestDisallowInterceptTouchEvent(true);
          startRawX = e.getRawX(); startRawY = e.getRawY(); startW = lp.width; startH = lp.height;
          resizeUnlocked = false; h.postDelayed(unlockResize, 220); return true;
        } else if(act == MotionEvent.ACTION_MOVE){
          if(!resizeUnlocked) return true;
          int nw = Math.max(minW, Math.min(root.getWidth() - lp.leftMargin - dp(6), (int)(startW + (e.getRawX() - startRawX))));
          int nh = Math.max(minH, Math.min(botLimit - lp.topMargin, (int)(startH + (e.getRawY() - startRawY))));
          lp.width = nw; lp.height = nh; box.setLayoutParams(lp); content.invalidate(); return true;
        } else if(act == MotionEvent.ACTION_UP || act == MotionEvent.ACTION_CANCEL){
          h.removeCallbacks(unlockResize); box.animate().alpha(1f).setDuration(100).start();
          if(resizeUnlocked){
            sp.edit().putInt("ww_" + ori + wid, lp.width).putInt("wh_" + ori + wid, lp.height).apply();
            if(hostView != null){
              int dw = pxToDp(lp.width), dh = pxToDp(lp.height);
              try{ hostView.updateAppWidgetSize(null, dw, dh, dw, dh); }catch(Exception ex){}
            }
          }
          resizeUnlocked = false; return true;
        }
        return false;
      }
    });

    if(hostView != null){
      int dw = pxToDp(curW), dh = pxToDp(curH);
      try{ hostView.updateAppWidgetSize(null, dw, dh, dw, dh); }catch(Exception ex){}
    }

    root.addView(box, lp);
  }

  String widgetTypeName(String t){
    if("clock".equals(t)) return "Clock";
    if("cal".equals(t)) return "Calendar";
    if("weather".equals(t)) return "Weather";
    if("world".equals(t)) return "World Clock";
    if("bat".equals(t)) return "Battery";
    if("note".equals(t)) return "Note";
    if("photo".equals(t)) return "Photo";
    if("music".equals(t)) return "Music";
    return "Widget";
  }

  void sendMediaKey(int keyCode){
    try{
      android.media.AudioManager am = (android.media.AudioManager)getSystemService(AUDIO_SERVICE);
      long now = SystemClock.uptimeMillis();
      am.dispatchMediaKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_DOWN, keyCode, 0));
      am.dispatchMediaKeyEvent(new KeyEvent(now, now, KeyEvent.ACTION_UP, keyCode, 0));
    }catch(Exception e){}
  }

  void openMusicApp(){
    for(String want : new String[]{"apple.android.music", "spotify", "youtube.music", "music", "vlc"}){
      for(ResolveInfo r : apps){
        if(r.activityInfo.packageName.toLowerCase(Locale.US).contains(want)){
          launchApp(r);
          return;
        }
      }
    }
    Toast.makeText(this, "No music app found", Toast.LENGTH_SHORT).show();
  }

  Bitmap musicArtBitmap(int s){
    Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888);
    Canvas c = new Canvas(b);
    Path clip = new Path();
    clip.addRoundRect(new RectF(0, 0, s, s), s*0.20f, s*0.20f, Path.Direction.CW);
    c.clipPath(clip);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setShader(new LinearGradient(0, 0, s, s, 0xffff5c77, 0xfff51936, Shader.TileMode.CLAMP));
    c.drawRect(0, 0, s, s, p); p.setShader(null);
    Path note = new Path();
    note.moveTo(s*0.37f,s*0.28f); note.lineTo(s*0.72f,s*0.20f); note.lineTo(s*0.72f,s*0.31f); note.lineTo(s*0.37f,s*0.39f); note.close();
    note.addRect(s*0.37f,s*0.28f,s*0.44f,s*0.69f,Path.Direction.CW); note.addRect(s*0.65f,s*0.21f,s*0.72f,s*0.62f,Path.Direction.CW);
    note.addOval(new RectF(s*0.23f,s*0.61f,s*0.44f,s*0.76f),Path.Direction.CW); note.addOval(new RectF(s*0.51f,s*0.54f,s*0.72f,s*0.69f),Path.Direction.CW);
    p.setColor(0x30000000); c.save(); c.translate(0,s*0.03f); c.drawPath(note,p); c.restore();
    p.setColor(Color.WHITE); c.drawPath(note,p);
    finishMacIcon(c, s);
    return b;
  }

  void buildAllWidgets(int w, int ht, boolean land){
    int sq = dp(land ? 136 : 154);
    int gap = dp(12);
    int leftX = land ? dp(18) : Math.max(dp(12), (w - (sq * 2 + gap)) / 2);
    int topY = dp(40);
    int wideW = sq * 2 + gap;

    List<String> list = getWidgetList();
    int idx = 0;
    for(final String wid : list){
      String type = wid.contains(":") ? wid.substring(0, wid.indexOf(':')) : wid;
      int wtint = widgetTintFor(wid);
      boolean darkW = widgetIsDarkFor(wid);
      int cascade = (idx % 5) * dp(18);

      if("clock".equals(type)){
        int face = sp.getInt("ck_face_" + wid, 0);
        int tzIdx = sp.getInt("ck_tz_" + wid, 0);
        String tzId = CLOCK_TZ_LIST[Math.max(0, Math.min(CLOCK_TZ_LIST.length - 1, tzIdx))][1];
        boolean h24 = sp.getBoolean("ck_24_" + wid, false);
        Glass ck = new Glass(24); ck.tint = wtint; ck.setGravity(Gravity.CENTER);
        ck.setPadding(dp(8), dp(8), dp(8), dp(8));
        MacClockFaceView cv = new MacClockFaceView(face, tzId, h24, false, darkW);
        liveViews.add(cv);
        ck.addView(cv, -1, -1);
        int dx = idx == 0 ? leftX : leftX + cascade;
        int dy = idx == 0 ? topY : topY + dp(40) + cascade;
        addWidgetCard(wid, type, ck, -1, null, darkW, dx, dy, sq, sq, new Runnable(){
          public void run(){ openSingleWidgetSettings(wid, "clock"); }
        });
      } else if("cal".equals(type)){
        Glass cal = new Glass(24); cal.tint = wtint;
        cal.addView(new MacCalendarView(darkW), -1, -1);
        int dx = idx == 1 ? leftX + sq + gap : leftX + cascade;
        int dy = idx == 1 ? topY : topY + dp(40) + cascade;
        addWidgetCard(wid, type, cal, -1, null, darkW, dx, dy, sq, sq, new Runnable(){
          public void run(){ openSingleWidgetSettings(wid, "cal"); }
        });
      } else if("weather".equals(type)){
        LinearLayout wx = new LinearLayout(this); wx.setOrientation(LinearLayout.VERTICAL);
        GradientDrawable wbg = new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{0xdc1d3557, 0xdc2a4d78});
        wbg.setCornerRadius(dp(24)); wbg.setStroke(dp(1), 0x44ffffff);
        wx.setBackground(wbg); wx.setPadding(dp(15), dp(11), dp(15), dp(11));

        LinearLayout topRow = new LinearLayout(this); topRow.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout leftInfo = new LinearLayout(this); leftInfo.setOrientation(1);
        String city = sp.getString("wx_city_" + wid, sp.getString("w_city", "Kolkata"));
        String temp = sp.getString("wx_temp_" + wid, sp.getString("w_temp", "24°"));
        String cond = sp.getString("wx_cond_" + wid, sp.getString("w_cond", "Clear Night"));
        TextView cTv = text(city + " ⌖", 13.5f); cTv.setTypeface(Typeface.DEFAULT_BOLD); leftInfo.addView(cTv);
        TextView tTv = text(temp, 32f); tTv.setTypeface(Typeface.create("sans-serif-light", Typeface.NORMAL)); leftInfo.addView(tTv);
        topRow.addView(leftInfo, new LinearLayout.LayoutParams(0, -2, 1));

        LinearLayout rightInfo = new LinearLayout(this); rightInfo.setOrientation(1); rightInfo.setGravity(Gravity.RIGHT);
        TextView icoTv = text("☾", 19f); icoTv.setTextColor(0xffffd60a); rightInfo.addView(icoTv);
        TextView dTv = text(cond, 12f); dTv.setTypeface(Typeface.DEFAULT_BOLD); rightInfo.addView(dTv);
        TextView hlTv = text("H:27°  L:18°", 11f); hlTv.setAlpha(0.85f); rightInfo.addView(hlTv);
        topRow.addView(rightInfo); wx.addView(topRow);

        View sep = new View(this); sep.setBackgroundColor(0x28ffffff);
        LinearLayout.LayoutParams spLp = new LinearLayout.LayoutParams(-1, dp(1)); spLp.topMargin = dp(6); spLp.bottomMargin = dp(6);
        wx.addView(sep, spLp);

        LinearLayout hrs = new LinearLayout(this);
        String[][] slots = {{"Now","☾",temp},{"1AM","☾","23°"},{"4AM","☁","21°"},{"7AM","☀","22°"},{"10AM","☀","26°"}};
        for(String[] sl : slots){
          LinearLayout col = new LinearLayout(this); col.setOrientation(1); col.setGravity(Gravity.CENTER_HORIZONTAL);
          TextView h1 = text(sl[0], 10f); h1.setAlpha(0.8f); col.addView(h1);
          TextView h2 = text(sl[1], 12.5f); h2.setPadding(0, dp(2), 0, dp(2)); col.addView(h2);
          TextView h3 = text(sl[2], 11f); h3.setTypeface(Typeface.DEFAULT_BOLD); col.addView(h3);
          hrs.addView(col, new LinearLayout.LayoutParams(0, -2, 1));
        }
        wx.addView(hrs);

        int wxX = land ? leftX + sq * 2 + gap * 2 : leftX;
        int wxY = land ? topY : topY + sq + gap;
        addWidgetCard(wid, type, wx, -1, null, true, wxX + (idx > 3 ? cascade : 0), wxY + (idx > 3 ? cascade : 0), wideW, dp(156), new Runnable(){
          public void run(){ openSingleWidgetSettings(wid, "weather"); }
        });
      } else if("world".equals(type)){
        Glass world = new Glass(22); world.tint = wtint;
        world.setPadding(dp(8), dp(10), dp(8), dp(10)); world.setGravity(Gravity.CENTER_VERTICAL);
        String[][] z = {{"Kolkata","Asia/Kolkata"},{"London","Europe/London"},{"New York","America/New_York"},{"Tokyo","Asia/Tokyo"}};
        int dialS = dp(52);
        for(String[] c : z){
          LinearLayout col = new LinearLayout(this); col.setOrientation(1); col.setGravity(Gravity.CENTER_HORIZONTAL);
          MacClockFaceView mini = new MacClockFaceView(0, c[1], false, true, darkW); liveViews.add(mini);
          col.addView(mini, dialS, dialS);
          TextView cn = uiText(c[0], 10f, darkW); cn.setTypeface(Typeface.DEFAULT_BOLD); cn.setPadding(0, dp(4), 0, 0); col.addView(cn);
          TextClock tc = new TextClock(this); tc.setTimeZone(c[1]);
          tc.setTextColor(darkW ? 0xbbffffff : 0x991d1d1f); tc.setTextSize(9.5f);
          tc.setFormat12Hour("h:mm a"); tc.setFormat24Hour("HH:mm"); col.addView(tc);
          world.addView(col, new LinearLayout.LayoutParams(0, -2, 1));
        }
        int wcX = leftX;
        int wcY = land ? topY + sq + gap : topY + sq + dp(156) + gap * 2;
        addWidgetCard(wid, type, world, -1, null, darkW, wcX, wcY, wideW, dp(112), new Runnable(){
          public void run(){ openSingleWidgetSettings(wid, "world"); }
        });
      } else if("bat".equals(type)){
        Glass bt = new Glass(24); bt.tint = wtint; bt.setOrientation(1); bt.setGravity(Gravity.CENTER);
        bt.setPadding(dp(8), dp(8), dp(8), dp(8));
        int pct = ((BatteryManager)getSystemService(BATTERY_SERVICE)).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY);
        bt.addView(new MacBatteryRingView(pct, darkW), new LinearLayout.LayoutParams(-1, 0, 1));
        TextView bLbl = uiText("Battery", 11f, darkW); bLbl.setTypeface(Typeface.DEFAULT_BOLD); bt.addView(bLbl);
        addWidgetCard(wid, type, bt, -1, null, darkW, leftX + cascade, topY + sq + gap + cascade, sq, dp(140), new Runnable(){
          public void run(){ openSingleWidgetSettings(wid, "bat"); }
        });
      } else if("note".equals(type)){
        Glass note = new Glass(24); note.tint = wtint; note.setOrientation(1);
        TextView hdr = text("  " + sp.getString("nt_title_" + wid, "Notes"), 12f); hdr.setTypeface(Typeface.DEFAULT_BOLD);
        hdr.setTextColor(0xff1d1d1f); hdr.setShadowLayer(0, 0, 0, 0);
        GradientDrawable hbg = new GradientDrawable(); hbg.setColor(0xffffd60a);
        hbg.setCornerRadii(new float[]{dp(22),dp(22),dp(22),dp(22),0,0,0,0});
        hdr.setBackground(hbg); hdr.setPadding(dp(10), dp(7), dp(10), dp(7));
        note.addView(hdr, -1, -2);
        TextView ntBody = uiText(sp.getString("nt_body_" + wid, "Tap to edit this note..."), 12f, darkW);
        ntBody.setPadding(dp(12), dp(8), dp(12), dp(10)); ntBody.setMaxLines(6); ntBody.setEllipsize(TextUtils.TruncateAt.END);
        note.addView(ntBody, -1, -1);
        addWidgetCard(wid, type, note, -1, null, darkW, leftX + sq + gap + cascade, topY + sq + gap + cascade, sq, dp(144), new Runnable(){
          public void run(){ openSingleWidgetSettings(wid, "note"); }
        });
      } else if("photo".equals(type)){
        final PhotoWidgetView pv = new PhotoWidgetView(wid);
        photoViews.add(pv);
        addWidgetCard(wid, type, pv, -1, null, true, leftX + cascade, topY + dp(80) + cascade, sq, sq, new Runnable(){
          public void run(){
            if(pv.files.size() == 0){
              openSingleWidgetSettings(wid, "photo");
            } else if(pv.files.size() > 1){
              pv.nextPhoto();
            } else {
              openSingleWidgetSettings(wid, "photo");
            }
          }
        });
      } else if("music".equals(type)){
        int mStyle = sp.getInt("ms_style_" + wid, 0);
        final MacMusicWidgetView mv = new MacMusicWidgetView(wid, mStyle, darkW, wtint);
        musicViews.add(mv);
        int defMW = (mStyle == 3) ? wideW : sq;
        int defMH = (mStyle == 3) ? dp(138) : sq;
        addWidgetCard(wid, type, mv, -1, null, mStyle == 2 || darkW, leftX + cascade, topY + sq + gap + cascade, defMW, defMH, null);
      }
      idx++;
    }

    // Third-Party Android App Widgets
    Set<String> extIds = sp.getStringSet("ext_widgets", null);
    if(extIds != null){
      int offset = 0;
      for(String idStr : extIds){
        try{
          int awId = Integer.parseInt(idStr);
          AppWidgetProviderInfo info = awm.getAppWidgetInfo(awId);
          if(info == null) continue;
          AppWidgetHostView hv = awh.createView(this, awId, info);
          hv.setAppWidget(awId, info);
          int defW = Math.max(dp(150), Math.min(wideW, info.minWidth > 0 ? info.minWidth + dp(24) : wideW));
          int defH = Math.max(dp(110), Math.min(dp(260), info.minHeight > 0 ? info.minHeight + dp(24) : dp(140)));
          addWidgetCard("aw_" + awId, "ext", hv, awId, hv, true, leftX + dp(offset * 12), topY + dp(180 + offset * 24), defW, defH, null);
          offset++;
        }catch(Exception e){}
      }
    }
  }

  // ===== SEPARATE SETTINGS WINDOW FOR EACH INDIVIDUAL WIDGET =====

  void openSingleWidgetSettings(final String wid, final String type){
    closeAllOverlays();
    final boolean dark = isDarkUi();
    final int w = isLand() ? dp(400) : root.getWidth() - dp(26);
    Glass g = new Glass(20); g.tint = sheetTint(); g.strokeColor = sheetStroke();
    g.setOrientation(1); g.setClickable(true);

    g.addView(macTitleBar(widgetTypeName(type) + " Settings", new Runnable(){ public void run(){ closeAllOverlays(); }}));
    View sep = new View(this); sep.setBackgroundColor(dark ? 0x22ffffff : 0x18000000);
    g.addView(sep, -1, dp(1));

    ScrollView sv = new ScrollView(this);
    LinearLayout body = new LinearLayout(this); body.setOrientation(1); body.setPadding(dp(16), dp(12), dp(16), dp(12));

    // Per-widget glass style (except Weather & Photo)
    if(!"weather".equals(type) && !"photo".equals(type)){
      TextView thLbl = uiText("WIDGET GLASS THEME", 10.5f, dark); thLbl.setAlpha(0.6f); thLbl.setTypeface(Typeface.DEFAULT_BOLD);
      thLbl.setPadding(0, 0, 0, dp(6)); body.addView(thLbl);
      LinearLayout thRow = new LinearLayout(this);
      String[] thNames = {"Light", "Dark", "Liquid"};
      int curTh = widgetThemeFor(wid);
      for(int i = 0; i < 3; i++){
        final int idx = i;
        View pill = macPillButton(thNames[i], curTh == i, new View.OnClickListener(){
          public void onClick(View v){ sp.edit().putInt("w_th_" + wid, idx).apply(); openSingleWidgetSettings(wid, type); }
        });
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, -2, 1); if(i > 0) plp.leftMargin = dp(8);
        thRow.addView(pill, plp);
      }
      body.addView(thRow);
    }

    // 1. CLOCK SETTINGS (6 Clock Faces + Timezone + 24h)
    if("clock".equals(type)){
      TextView fLbl = uiText("CLOCK FACE", 10.5f, dark); fLbl.setAlpha(0.6f); fLbl.setTypeface(Typeface.DEFAULT_BOLD);
      fLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(fLbl);
      int curFace = sp.getInt("ck_face_" + wid, 0);
      for(int r = 0; r < 2; r++){
        LinearLayout fRow = new LinearLayout(this);
        for(int c = 0; c < 3; c++){
          final int fIdx = r * 3 + c;
          View pill = macPillButton(CLOCK_FACE_NAMES[fIdx], curFace == fIdx, new View.OnClickListener(){
            public void onClick(View v){ sp.edit().putInt("ck_face_" + wid, fIdx).apply(); openSingleWidgetSettings(wid, type); }
          });
          LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, -2, 1); if(c > 0) plp.leftMargin = dp(6);
          fRow.addView(pill, plp);
        }
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2); if(r > 0) rlp.topMargin = dp(6);
        body.addView(fRow, rlp);
      }

      TextView tzLbl = uiText("TIMEZONE", 10.5f, dark); tzLbl.setAlpha(0.6f); tzLbl.setTypeface(Typeface.DEFAULT_BOLD);
      tzLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(tzLbl);
      int curTz = sp.getInt("ck_tz_" + wid, 0);
      HorizontalScrollView tzSc = new HorizontalScrollView(this); tzSc.setHorizontalScrollBarEnabled(false);
      LinearLayout tzRow = new LinearLayout(this);
      for(int i = 0; i < CLOCK_TZ_LIST.length; i++){
        final int tIdx = i;
        View pill = macPillButton(CLOCK_TZ_LIST[i][0], curTz == i, new View.OnClickListener(){
          public void onClick(View v){ sp.edit().putInt("ck_tz_" + wid, tIdx).apply(); openSingleWidgetSettings(wid, type); }
        });
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(-2, -2); if(i > 0) plp.leftMargin = dp(6);
        tzRow.addView(pill, plp);
      }
      tzSc.addView(tzRow); body.addView(tzSc);

      boolean h24 = sp.getBoolean("ck_24_" + wid, false);
      LinearLayout hRow = new LinearLayout(this); hRow.setGravity(Gravity.CENTER_VERTICAL); hRow.setPadding(0, dp(12), 0, 0);
      hRow.addView(uiText("24-Hour Format (Digital/Flip)", 13.5f, dark), new LinearLayout.LayoutParams(0, -2, 1));
      hRow.addView(macSwitch(h24, new Runnable(){
        public void run(){ sp.edit().putBoolean("ck_24_" + wid, !sp.getBoolean("ck_24_" + wid, false)).apply(); }
      }));
      body.addView(hRow);
    }

    // 2. PHOTO WIDGET SETTINGS (Multi-photo album, slideshow interval, Fill/Fit, Frame, Filter, Caption)
    final EditText[] capRef = new EditText[1];
    if("photo".equals(type)){
      List<String> files = getPhotoWidgetFiles(wid);
      TextView pCount = uiText("PHOTOS IN WIDGET (" + files.size() + ")", 10.5f, dark);
      pCount.setAlpha(0.6f); pCount.setTypeface(Typeface.DEFAULT_BOLD); pCount.setPadding(0, 0, 0, dp(6));
      body.addView(pCount);

      LinearLayout pActs = new LinearLayout(this);
      View addP = macPillButton("+ Add Photo", true, new View.OnClickListener(){
        public void onClick(View v){
          pendingPhotoWid = wid;
          startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"), REQ_PHOTO_WIDGET);
        }
      });
      View clrP = macPillButton("Clear Photos", false, new View.OnClickListener(){
        public void onClick(View v){ clearPhotoWidgetFiles(wid); openSingleWidgetSettings(wid, type); }
      });
      pActs.addView(addP, new LinearLayout.LayoutParams(0, -2, 1));
      LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(0, -2, 1); clp.leftMargin = dp(8);
      pActs.addView(clrP, clp); body.addView(pActs);

      // Slideshow interval
      TextView iLbl = uiText("SLIDESHOW INTERVAL", 10.5f, dark); iLbl.setAlpha(0.6f); iLbl.setTypeface(Typeface.DEFAULT_BOLD);
      iLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(iLbl);
      final int[] ints = {0, 10, 30, 60, 300};
      String[] iNames = {"Off", "10s", "30s", "1m", "5m"};
      int curInt = sp.getInt("pw_int_" + wid, 30);
      LinearLayout iRow = new LinearLayout(this);
      for(int i = 0; i < ints.length; i++){
        final int val = ints[i];
        View pill = macPillButton(iNames[i], curInt == val, new View.OnClickListener(){
          public void onClick(View v){ sp.edit().putInt("pw_int_" + wid, val).apply(); openSingleWidgetSettings(wid, type); }
        });
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, -2, 1); if(i > 0) plp.leftMargin = dp(5);
        iRow.addView(pill, plp);
      }
      body.addView(iRow);

      // Frame Style
      TextView frLbl = uiText("FRAME STYLE", 10.5f, dark); frLbl.setAlpha(0.6f); frLbl.setTypeface(Typeface.DEFAULT_BOLD);
      frLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(frLbl);
      String[] frNames = {"Rounded", "Polaroid", "Circle"};
      int curFr = sp.getInt("pw_frame_" + wid, 0);
      LinearLayout frRow = new LinearLayout(this);
      for(int i = 0; i < 3; i++){
        final int idx = i;
        View pill = macPillButton(frNames[i], curFr == i, new View.OnClickListener(){
          public void onClick(View v){ sp.edit().putInt("pw_frame_" + wid, idx).apply(); openSingleWidgetSettings(wid, type); }
        });
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, -2, 1); if(i > 0) plp.leftMargin = dp(6);
        frRow.addView(pill, plp);
      }
      body.addView(frRow);

      // Scale Mode
      TextView scLbl = uiText("IMAGE FIT", 10.5f, dark); scLbl.setAlpha(0.6f); scLbl.setTypeface(Typeface.DEFAULT_BOLD);
      scLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(scLbl);
      int curSc = sp.getInt("pw_scale_" + wid, 0);
      LinearLayout scRow = new LinearLayout(this);
      scRow.addView(macPillButton("Fill (Crop)", curSc == 0, new View.OnClickListener(){
        public void onClick(View v){ sp.edit().putInt("pw_scale_" + wid, 0).apply(); openSingleWidgetSettings(wid, type); }
      }), new LinearLayout.LayoutParams(0, -2, 1));
      LinearLayout.LayoutParams slp2 = new LinearLayout.LayoutParams(0, -2, 1); slp2.leftMargin = dp(8);
      scRow.addView(macPillButton("Fit (Whole)", curSc == 1, new View.OnClickListener(){
        public void onClick(View v){ sp.edit().putInt("pw_scale_" + wid, 1).apply(); openSingleWidgetSettings(wid, type); }
      }), slp2);
      body.addView(scRow);

      // Filter
      TextView flLbl = uiText("FILTER", 10.5f, dark); flLbl.setAlpha(0.6f); flLbl.setTypeface(Typeface.DEFAULT_BOLD);
      flLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(flLbl);
      String[] flNames = {"None", "B&W", "Warm", "Vintage"};
      int curFl = sp.getInt("pw_filter_" + wid, 0);
      LinearLayout flRow = new LinearLayout(this);
      for(int i = 0; i < 4; i++){
        final int idx = i;
        View pill = macPillButton(flNames[i], curFl == i, new View.OnClickListener(){
          public void onClick(View v){ sp.edit().putInt("pw_filter_" + wid, idx).apply(); openSingleWidgetSettings(wid, type); }
        });
        LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, -2, 1); if(i > 0) plp.leftMargin = dp(5);
        flRow.addView(pill, plp);
      }
      body.addView(flRow);

      // Caption
      TextView capLbl = uiText("CAPTION OVERLAY (OPTIONAL)", 10.5f, dark); capLbl.setAlpha(0.6f); capLbl.setTypeface(Typeface.DEFAULT_BOLD);
      capLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(capLbl);
      capRef[0] = macInput("e.g. Summer 2026", sp.getString("pw_cap_" + wid, ""));
      capRef[0].setSingleLine();
      body.addView(capRef[0]);
    }

    // 3. WEATHER SETTINGS
    final EditText[] wxRef = new EditText[3];
    if("weather".equals(type)){
      wxRef[0] = macInput("City", sp.getString("wx_city_" + wid, sp.getString("w_city", "Kolkata")));
      wxRef[1] = macInput("Temperature (e.g. 24°)", sp.getString("wx_temp_" + wid, sp.getString("w_temp", "24°")));
      wxRef[2] = macInput("Condition (e.g. Clear Night)", sp.getString("wx_cond_" + wid, sp.getString("w_cond", "Clear Night")));
      LinearLayout.LayoutParams ip = new LinearLayout.LayoutParams(-1, -2); ip.topMargin = dp(8);
      body.addView(wxRef[0], ip); body.addView(wxRef[1], ip); body.addView(wxRef[2], ip);
    }

    // 3b. MUSIC WIDGET SETTINGS (4 Styles + Live Media Access)
    if("music".equals(type)){
      TextView msLbl = uiText("MUSIC WIDGET STYLE", 10.5f, dark); msLbl.setAlpha(0.6f); msLbl.setTypeface(Typeface.DEFAULT_BOLD);
      msLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(msLbl);
      int curMs = sp.getInt("ms_style_" + wid, 0);
      for(int r = 0; r < 2; r++){
        LinearLayout mRow = new LinearLayout(this);
        for(int c = 0; c < 2; c++){
          final int mIdx = r * 2 + c;
          View pill = macPillButton(MUSIC_STYLE_NAMES[mIdx], curMs == mIdx, new View.OnClickListener(){
            public void onClick(View v){ sp.edit().putInt("ms_style_" + wid, mIdx).apply(); openSingleWidgetSettings(wid, type); }
          });
          LinearLayout.LayoutParams plp = new LinearLayout.LayoutParams(0, -2, 1); if(c > 0) plp.leftMargin = dp(8);
          mRow.addView(pill, plp);
        }
        LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2); if(r > 0) rlp.topMargin = dp(6);
        body.addView(mRow, rlp);
      }

      boolean granted = hasMediaListenerAccess();
      View permBtn = macPillButton(granted ? "Live Album Art Sync: Connected ✓" : "Grant Live Album Art & Song Sync ↗", !granted, new View.OnClickListener(){
        public void onClick(View v){ go(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)); }
      });
      LinearLayout.LayoutParams pLp = new LinearLayout.LayoutParams(-1, -2); pLp.topMargin = dp(12);
      body.addView(permBtn, pLp);
    }

    // 4. NOTE SETTINGS
    final EditText[] ntRef = new EditText[2];
    if("note".equals(type)){
      ntRef[0] = macInput("Note Title", sp.getString("nt_title_" + wid, "Notes"));
      ntRef[0].setSingleLine();
      ntRef[1] = macInput("Write your note...", sp.getString("nt_body_" + wid, ""));
      ntRef[1].setMinLines(4); ntRef[1].setGravity(Gravity.TOP | Gravity.LEFT);
      LinearLayout.LayoutParams ip = new LinearLayout.LayoutParams(-1, -2); ip.topMargin = dp(8);
      body.addView(ntRef[0], ip); body.addView(ntRef[1], ip);
    }

    sv.addView(body);
    g.addView(sv, new LinearLayout.LayoutParams(-1, Math.min(dp(420), (int)(root.getHeight() * 0.60f))));

    LinearLayout foot = new LinearLayout(this); foot.setGravity(Gravity.RIGHT);
    foot.setPadding(dp(14), dp(8), dp(14), dp(14));
    View remBtn = macPillButton("Remove", false, new View.OnClickListener(){
      public void onClick(View v){ removeWidgetInstance(wid); }
    });
    ((TextView)remBtn).setTextColor(0xffff453a);
    View doneBtn = macPillButton("Done", true, new View.OnClickListener(){
      public void onClick(View v){
        if("photo".equals(type) && capRef[0] != null){
          sp.edit().putString("pw_cap_" + wid, capRef[0].getText().toString()).apply();
        }
        if("weather".equals(type) && wxRef[0] != null){
          sp.edit()
            .putString("wx_city_" + wid, wxRef[0].getText().toString())
            .putString("wx_temp_" + wid, wxRef[1].getText().toString())
            .putString("wx_cond_" + wid, wxRef[2].getText().toString()).apply();
        }
        if("note".equals(type) && ntRef[0] != null){
          sp.edit()
            .putString("nt_title_" + wid, ntRef[0].getText().toString())
            .putString("nt_body_" + wid, ntRef[1].getText().toString()).apply();
        }
        layoutDesk();
      }
    });
    foot.addView(remBtn);
    LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(-2, -2); dlp.leftMargin = dp(10);
    foot.addView(doneBtn, dlp);
    g.addView(foot);

    modal = g; root.addView(g, new FrameLayout.LayoutParams(w, -2, Gravity.CENTER));
    animateIn(g);
  }

  // ===== macOS WIDGET GALLERY (Add Multiple Instances of Any Widget + Appearance) =====

  void openWidgetGallery(){
    closeAllOverlays();
    final boolean dark = isDarkUi();
    final int w = isLand() ? dp(420) : root.getWidth() - dp(24);
    Glass g = new Glass(20); g.tint = sheetTint(); g.strokeColor = sheetStroke();
    g.setOrientation(1); g.setClickable(true);

    g.addView(macTitleBar("Widget Gallery & Theme", new Runnable(){ public void run(){ closeAllOverlays(); }}));
    View sep = new View(this); sep.setBackgroundColor(dark ? 0x22ffffff : 0x18000000);
    g.addView(sep, -1, dp(1));

    ScrollView sv = new ScrollView(this);
    LinearLayout body = new LinearLayout(this); body.setOrientation(1); body.setPadding(dp(16), dp(12), dp(16), dp(12));

    // Launcher Light / Dark Mode
    TextView modeLbl = uiText("LAUNCHER APPEARANCE", 10.5f, dark); modeLbl.setAlpha(0.6f); modeLbl.setTypeface(Typeface.DEFAULT_BOLD);
    modeLbl.setPadding(0, 0, 0, dp(6)); body.addView(modeLbl);
    LinearLayout modeRow = new LinearLayout(this);
    modeRow.addView(macPillButton("Light Mode", !dark, new View.OnClickListener(){
      public void onClick(View v){ sp.edit().putBoolean("dark_ui", false).apply(); openWidgetGallery(); }
    }), new LinearLayout.LayoutParams(0, -2, 1));
    LinearLayout.LayoutParams dLp = new LinearLayout.LayoutParams(0, -2, 1); dLp.leftMargin = dp(8);
    modeRow.addView(macPillButton("Dark Mode", dark, new View.OnClickListener(){
      public void onClick(View v){ sp.edit().putBoolean("dark_ui", true).apply(); openWidgetGallery(); }
    }), dLp);
    body.addView(modeRow);

    // Glass Material Switcher: Frosted Glass vs Liquid Glass (separate themes)
    final boolean liq = isLiquidGlass();
    TextView matLbl = uiText("GLASS MATERIAL", 10.5f, dark); matLbl.setAlpha(0.6f); matLbl.setTypeface(Typeface.DEFAULT_BOLD);
    matLbl.setPadding(0, dp(12), 0, dp(6)); body.addView(matLbl);
    LinearLayout matRow = new LinearLayout(this);
    matRow.addView(macPillButton("Frosted Glass", !liq, new View.OnClickListener(){
      public void onClick(View v){ sp.edit().putBoolean("liquid_glass", false).apply(); layoutDesk(); openWidgetGallery(); }
    }), new LinearLayout.LayoutParams(0, -2, 1));
    LinearLayout.LayoutParams mLp = new LinearLayout.LayoutParams(0, -2, 1); mLp.leftMargin = dp(8);
    matRow.addView(macPillButton("Liquid Glass", liq, new View.OnClickListener(){
      public void onClick(View v){ sp.edit().putBoolean("liquid_glass", true).apply(); layoutDesk(); openWidgetGallery(); }
    }), mLp);
    body.addView(matRow);

    TextView addLbl = uiText("ADD macOS WIDGETS (UNLIMITED COPIES)", 10.5f, dark);
    addLbl.setAlpha(0.6f); addLbl.setTypeface(Typeface.DEFAULT_BOLD);
    addLbl.setPadding(0, dp(14), 0, dp(6)); body.addView(addLbl);

    final String[][] catalog = {
      {"clock", "Clock Widget", "6 clock faces + custom timezone"},
      {"photo", "Photo Widget", "Slideshow, frames, filters & captions"},
      {"music", "Music Widget", "macOS Now Playing with media controls"},
      {"cal", "Calendar Widget", "Monthly grid with red today marker"},
      {"weather", "Weather Widget", "City, temperature & hourly forecast"},
      {"world", "World Clock", "4 live miniature day/night dials"},
      {"bat", "Battery Ring", "Circular battery percentage ring"},
      {"note", "Quick Note", "Sticky note with macOS yellow bar"}
    };

    for(int i = 0; i < catalog.length; i++){
      final String type = catalog[i][0];
      LinearLayout row = new LinearLayout(this); row.setGravity(Gravity.CENTER_VERTICAL);
      row.setPadding(dp(12), dp(9), dp(12), dp(9));
      GradientDrawable rbg = new GradientDrawable(); rbg.setCornerRadius(dp(12));
      rbg.setColor(dark ? 0x16ffffff : 0x10000000); row.setBackground(rbg);
      LinearLayout tCol = new LinearLayout(this); tCol.setOrientation(1);
      TextView t1 = uiText(catalog[i][1], 13.5f, dark); t1.setTypeface(Typeface.DEFAULT_BOLD);
      TextView t2 = uiText(catalog[i][2], 11f, dark); t2.setAlpha(0.65f);
      tCol.addView(t1); tCol.addView(t2);
      row.addView(tCol, new LinearLayout.LayoutParams(0, -2, 1));
      TextView addB = uiText("+ Add", 13f, dark); addB.setTextColor(0xff007aff); addB.setTypeface(Typeface.DEFAULT_BOLD);
      row.addView(addB);
      row.setOnClickListener(new View.OnClickListener(){
        public void onClick(View v){
          String newId = addWidgetInstance(type);
          layoutDesk();
          if("photo".equals(type) || "clock".equals(type)){
            openSingleWidgetSettings(newId, type);
          } else {
            Toast.makeText(Main.this, widgetTypeName(type) + " added! Press & hold to move or edit.", Toast.LENGTH_SHORT).show();
          }
        }
      });
      LinearLayout.LayoutParams rlp = new LinearLayout.LayoutParams(-1, -2); rlp.topMargin = dp(6);
      body.addView(row, rlp);
    }

    // Add 3rd-party Android App Widget
    View extBtn = macPillButton("+ Add Third-Party App Widget", true, new View.OnClickListener(){
      public void onClick(View v){ openAppWidgetPicker(); }
    });
    LinearLayout.LayoutParams eLp = new LinearLayout.LayoutParams(-1, -2); eLp.topMargin = dp(12);
    body.addView(extBtn, eLp);

    sv.addView(body);
    g.addView(sv, new LinearLayout.LayoutParams(-1, Math.min(dp(440), (int)(root.getHeight() * 0.64f))));

    LinearLayout foot = new LinearLayout(this); foot.setGravity(Gravity.RIGHT);
    foot.setPadding(dp(14), dp(8), dp(14), dp(14));
    foot.addView(macPillButton("Reset Positions", false, new View.OnClickListener(){
      public void onClick(View v){ resetWidgetLayout(); layoutDesk(); }
    }));
    LinearLayout.LayoutParams ml = new LinearLayout.LayoutParams(-2, -2); ml.leftMargin = dp(8);
    foot.addView(macPillButton("Done", true, new View.OnClickListener(){
      public void onClick(View v){ closeAllOverlays(); }
    }), ml);
    g.addView(foot);

    modal = g; root.addView(g, new FrameLayout.LayoutParams(w, -2, Gravity.CENTER));
    animateIn(g);
  }

  // ===== THIRD-PARTY APP WIDGET PICKER =====

  void openAppWidgetPicker(){
    closeAllOverlays();
    final boolean dark = isDarkUi();
    final int w = isLand() ? dp(440) : root.getWidth() - dp(24);
    final int ht = (int)(root.getHeight() * 0.72f);
    Glass g = new Glass(20); g.tint = sheetTint(); g.strokeColor = sheetStroke();
    g.setOrientation(1); g.setClickable(true);
    g.addView(macTitleBar("Add App Widget", new Runnable(){ public void run(){ closeAllOverlays(); }}));

    final EditText search = macInput("Search app widgets...", ""); search.setSingleLine();
    LinearLayout.LayoutParams slp = new LinearLayout.LayoutParams(-1, -2); slp.setMargins(dp(14), dp(2), dp(14), dp(10));
    g.addView(search, slp);

    final PackageManager pm = getPackageManager();
    final List<AppWidgetProviderInfo> allProviders = awm.getInstalledProviders();
    Collections.sort(allProviders, new Comparator<AppWidgetProviderInfo>(){
      public int compare(AppWidgetProviderInfo a, AppWidgetProviderInfo b){
        String la = a.loadLabel(pm); if(la == null) la = "";
        String lb = b.loadLabel(pm); if(lb == null) lb = "";
        return la.compareToIgnoreCase(lb);
      }
    });

    final List<AppWidgetProviderInfo> filtered = new ArrayList<AppWidgetProviderInfo>(allProviders);
    ListView lv = new ListView(this); lv.setDivider(null); lv.setPadding(dp(10), 0, dp(10), dp(10)); lv.setClipToPadding(false);

    final BaseAdapter adapter = new BaseAdapter(){
      public int getCount(){ return filtered.size(); }
      public Object getItem(int i){ return filtered.get(i); }
      public long getItemId(int i){ return i; }
      public View getView(int i, View c, ViewGroup p){
        final AppWidgetProviderInfo info = filtered.get(i);
        LinearLayout row = new LinearLayout(Main.this); row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(10), dp(9), dp(10), dp(9));
        GradientDrawable rbg = new GradientDrawable(); rbg.setCornerRadius(dp(12));
        rbg.setColor(dark ? 0x16ffffff : 0x10000000); row.setBackground(rbg);
        ImageView iv = new ImageView(Main.this);
        try{ iv.setImageDrawable(pm.getApplicationIcon(info.provider.getPackageName())); }catch(Exception e){}
        row.addView(iv, dp(36), dp(36));
        LinearLayout txtCol = new LinearLayout(Main.this); txtCol.setOrientation(1); txtCol.setPadding(dp(12), 0, 0, 0);
        String wLabel = info.loadLabel(pm); if(wLabel == null || wLabel.length() == 0) wLabel = info.provider.getShortClassName();
        String appName = info.provider.getPackageName();
        try{ appName = pm.getApplicationLabel(pm.getApplicationInfo(appName, 0)).toString(); }catch(Exception e){}
        TextView t1 = uiText(wLabel, 13.5f, dark); t1.setTypeface(Typeface.DEFAULT_BOLD); t1.setSingleLine();
        TextView t2 = uiText(appName, 11.5f, dark); t2.setAlpha(0.65f); t2.setSingleLine();
        txtCol.addView(t1); txtCol.addView(t2);
        row.addView(txtCol, new LinearLayout.LayoutParams(0, -2, 1));
        TextView addBtn = uiText("+ Add", 12.5f, dark); addBtn.setTextColor(0xff007aff); addBtn.setTypeface(Typeface.DEFAULT_BOLD);
        row.addView(addBtn);
        FrameLayout wrap = new FrameLayout(Main.this); wrap.setPadding(0, dp(3), 0, dp(3)); wrap.addView(row, -1, -2);
        wrap.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ closeAllOverlays(); startAddAppWidget(info); }});
        return wrap;
      }
    };
    lv.setAdapter(adapter); g.addView(lv, new LinearLayout.LayoutParams(-1, 0, 1));
    search.addTextChangedListener(new TextWatcher(){
      public void beforeTextChanged(CharSequence a, int b, int c, int d){} public void afterTextChanged(Editable e){}
      public void onTextChanged(CharSequence q, int a, int b, int c){
        String s = q.toString().trim().toLowerCase(Locale.US); filtered.clear();
        for(AppWidgetProviderInfo info : allProviders){
          String wl = info.loadLabel(pm); if(wl == null) wl = "";
          if(wl.toLowerCase(Locale.US).contains(s) || info.provider.getPackageName().toLowerCase(Locale.US).contains(s)) filtered.add(info);
        }
        adapter.notifyDataSetChanged();
      }
    });
    modal = g; root.addView(g, new FrameLayout.LayoutParams(w, ht, Gravity.CENTER)); animateIn(g);
  }

  void startAddAppWidget(AppWidgetProviderInfo info){
    int id = awh.allocateAppWidgetId(); pendingWidgetId = id; pendingWidgetInfo = info;
    boolean allowed = false;
    try{ allowed = awm.bindAppWidgetIdIfAllowed(id, info.provider); }catch(Exception e){}
    if(allowed){ configureOrFinishWidget(id, info); }
    else {
      Intent bind = new Intent(AppWidgetManager.ACTION_APPWIDGET_BIND);
      bind.putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id);
      bind.putExtra(AppWidgetManager.EXTRA_APPWIDGET_PROVIDER, info.provider);
      try{ startActivityForResult(bind, REQ_BIND_WIDGET); }
      catch(Exception e){ awh.deleteAppWidgetId(id); Toast.makeText(this, "Cannot bind this widget", Toast.LENGTH_SHORT).show(); }
    }
  }

  void configureOrFinishWidget(int id, AppWidgetProviderInfo info){
    if(info != null && info.configure != null){
      Intent cfg = new Intent(AppWidgetManager.ACTION_APPWIDGET_CONFIGURE);
      cfg.setComponent(info.configure); cfg.putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id);
      try{ startActivityForResult(cfg, REQ_CONFIG_WIDGET); return; }catch(Exception e){}
    }
    saveAppWidgetId(id);
  }

  void saveAppWidgetId(int id){
    Set<String> set = sp.getStringSet("ext_widgets", null);
    set = set == null ? new HashSet<String>() : new HashSet<String>(set);
    set.add(String.valueOf(id));
    sp.edit().putBoolean("hide", false).putStringSet("ext_widgets", set).apply();
    pendingWidgetId = -1; pendingWidgetInfo = null;
    Toast.makeText(this, "Widget added! Press & hold to move.", Toast.LENGTH_SHORT).show();
    layoutDesk();
  }

  void removeAppWidget(int id){
    try{ awh.deleteAppWidgetId(id); }catch(Exception e){}
    Set<String> set = sp.getStringSet("ext_widgets", null);
    if(set != null){ set = new HashSet<String>(set); set.remove(String.valueOf(id)); sp.edit().putStringSet("ext_widgets", set).apply(); }
    layoutDesk();
  }

  void resetWidgetLayout(){
    SharedPreferences.Editor ed = sp.edit();
    String[] oris = {"p_","l_"};
    for(String o : oris) for(String id : getWidgetList()){
      ed.remove("wx_" + o + id).remove("wy_" + o + id).remove("ww_" + o + id).remove("wh_" + o + id);
    }
    Set<String> ext = sp.getStringSet("ext_widgets", null);
    if(ext != null) for(String o : oris) for(String s : ext){
      String id = "aw_" + s; ed.remove("wx_" + o + id).remove("wy_" + o + id).remove("ww_" + o + id).remove("wh_" + o + id);
    }
    ed.apply();
  }

  // ===== macOS PILL TOGGLE SWITCH & UI BUILDERS =====

  View macSwitch(final boolean initial, final Runnable onToggle){
    final FrameLayout sw = new FrameLayout(this);
    final int swW = dp(44), swH = dp(24);
    final GradientDrawable track = new GradientDrawable();
    track.setCornerRadius(swH / 2f); track.setColor(initial ? 0xff34c759 : 0x448e8e93);
    sw.setBackground(track);
    final View knob = new View(this);
    GradientDrawable kd = new GradientDrawable(); kd.setShape(GradientDrawable.OVAL); kd.setColor(Color.WHITE);
    knob.setBackground(kd);
    FrameLayout.LayoutParams klp = new FrameLayout.LayoutParams(dp(20), dp(20), Gravity.CENTER_VERTICAL | Gravity.LEFT);
    klp.leftMargin = dp(2); knob.setTranslationX(initial ? dp(20) : 0); sw.addView(knob, klp);
    final boolean[] state = new boolean[]{initial};
    sw.setOnClickListener(new View.OnClickListener(){
      public void onClick(View v){
        state[0] = !state[0]; track.setColor(state[0] ? 0xff34c759 : 0x448e8e93);
        knob.animate().translationX(state[0] ? dp(20) : 0).setDuration(140).setInterpolator(new DecelerateInterpolator()).start();
        if(onToggle != null) onToggle.run();
      }
    });
    sw.setLayoutParams(new LinearLayout.LayoutParams(swW, swH));
    return sw;
  }

  LinearLayout macTitleBar(String titleStr, final Runnable onClose){
    boolean dark = isDarkUi();
    LinearLayout tb = new LinearLayout(this); tb.setGravity(Gravity.CENTER_VERTICAL); tb.setPadding(dp(14), dp(12), dp(14), dp(10));
    int[] cols = {0xffff5f57, 0xfffebc2e, 0xff28c840};
    for(int k = 0; k < 3; k++){
      View d = dot(cols[k]);
      if(k == 0) d.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ if(onClose != null) onClose.run(); }});
      LinearLayout.LayoutParams l = new LinearLayout.LayoutParams(dp(12), dp(12)); l.rightMargin = dp(7); tb.addView(d, l);
    }
    TextView tt = uiText("  " + titleStr, 14.5f, dark); tt.setTypeface(Typeface.DEFAULT_BOLD);
    tb.addView(tt, new LinearLayout.LayoutParams(0, -2, 1)); return tb;
  }

  View macPillButton(String label, boolean primary, View.OnClickListener click){
    boolean dark = isDarkUi();
    TextView b = new TextView(this);
    b.setText(label); b.setTextSize(12.5f); b.setGravity(Gravity.CENTER); b.setTypeface(Typeface.DEFAULT_BOLD);
    b.setTextColor(primary ? Color.WHITE : (dark ? 0xffe5e5ea : 0xff1d1d1f));
    GradientDrawable bg = new GradientDrawable(); bg.setCornerRadius(dp(10));
    bg.setColor(primary ? 0xff007aff : (dark ? 0x26ffffff : 0x16000000));
    b.setBackground(bg); b.setPadding(dp(12), dp(9), dp(12), dp(9)); b.setOnClickListener(click);
    return b;
  }

  EditText macInput(String hint, String value){
    boolean dark = isDarkUi();
    EditText et = new EditText(this);
    et.setHint(hint); et.setText(value); et.setTextSize(14);
    et.setTextColor(dark ? Color.WHITE : 0xff1d1d1f); et.setHintTextColor(dark ? 0x88ffffff : 0x881d1d1f);
    GradientDrawable bg = new GradientDrawable(); bg.setCornerRadius(dp(10));
    bg.setColor(dark ? 0x1cffffff : 0x12000000); bg.setStroke(dp(1), dark ? 0x28ffffff : 0x20000000);
    et.setBackground(bg); et.setPadding(dp(12), dp(10), dp(12), dp(10)); return et;
  }

  void showMacPopover(String header, final String[] items, final int[] destructiveIdx, final Runnable[] actions, int gravity, int xOff, int yOff){
    closeAllOverlays();
    final boolean dark = isDarkUi();
    Glass m = new Glass(14); m.tint = sheetTint(); m.strokeColor = sheetStroke();
    m.setOrientation(1); m.setClickable(true); m.setPadding(dp(6), dp(6), dp(6), dp(6));
    if(header != null){
      TextView hTv = uiText(header, 11.5f, dark); hTv.setAlpha(0.6f); hTv.setTypeface(Typeface.DEFAULT_BOLD);
      hTv.setPadding(dp(10), dp(4), dp(10), dp(6)); m.addView(hTv);
      View sep = new View(this); sep.setBackgroundColor(dark ? 0x22ffffff : 0x18000000); m.addView(sep, -1, dp(1));
    }
    for(int k = 0; k < items.length; k++){
      final int idx = k; boolean isDest = false;
      if(destructiveIdx != null) for(int di : destructiveIdx) if(di == k) isDest = true;
      final TextView row = uiText(items[k], 14f, dark);
      if(isDest) row.setTextColor(0xffff453a);
      row.setPadding(dp(12), dp(9), dp(12), dp(9));
      final GradientDrawable rbg = new GradientDrawable(); rbg.setCornerRadius(dp(8)); rbg.setColor(0x00000000);
      row.setBackground(rbg);
      row.setOnTouchListener(new View.OnTouchListener(){
        public boolean onTouch(View v, MotionEvent e){
          if(e.getAction() == MotionEvent.ACTION_DOWN){ rbg.setColor(0xff007aff); row.setTextColor(Color.WHITE); }
          else if(e.getAction() == MotionEvent.ACTION_CANCEL || e.getAction() == MotionEvent.ACTION_UP){ rbg.setColor(0x00000000); }
          return false;
        }
      });
      row.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ closeAllOverlays(); if(actions[idx] != null) actions[idx].run(); }});
      m.addView(row, -1, -2);
    }
    FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(dp(252), -2, gravity);
    lp.leftMargin = xOff; lp.topMargin = yOff; modal = m; root.addView(m, lp); animateIn(m);
  }

  void desktopContextMenu(View anchor){
    showMacPopover(
      "Desktop",
      new String[]{"Widget Gallery & Theme...","Add App Widget...","Change Wallpaper...","Reset Widget Positions","Spotlight Search","Open Applications","About Glass Desk","Set as Default Launcher"},
      null,
      new Runnable[]{
        new Runnable(){ public void run(){ openWidgetGallery(); }},
        new Runnable(){ public void run(){ openAppWidgetPicker(); }},
        new Runnable(){ public void run(){ startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"), REQ_WALL); }},
        new Runnable(){ public void run(){ resetWidgetLayout(); layoutDesk(); }},
        new Runnable(){ public void run(){ openSpotlight(); }},
        new Runnable(){ public void run(){ openPad(); }},
        new Runnable(){ public void run(){ openAboutMac(); }},
        new Runnable(){ public void run(){ go(new Intent(Settings.ACTION_HOME_SETTINGS)); }}
      },
      Gravity.CENTER, 0, 0
    );
  }

  void options(final ResolveInfo r){
    final String k = key(r);
    final boolean hasCustom = customIconFile(k) != null;
    final boolean hidden = isAppHidden(k);
    final String hideLabel = hidden ? "Unhide App" : "Hide App";
    final Runnable uninstallAct = new Runnable(){
      public void run(){
        go(new Intent(Intent.ACTION_DELETE, Uri.parse("package:" + r.activityInfo.packageName)));
      }
    };
    if(hasCustom){
      showMacPopover(
        name(r),
        new String[]{"Pin / Unpin from Dock","Set Custom Icon (Image)","Reset Custom Icon", hideLabel, "App Info", "Uninstall App"},
        new int[]{2, 5},
        new Runnable[]{
          new Runnable(){ public void run(){ toggleDock(k); }},
          new Runnable(){ public void run(){ pendingIconKey = k; startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"), REQ_ICON); }},
          new Runnable(){ public void run(){ File f = customIconFile(k); if(f != null) f.delete(); sp.edit().remove("cicon_"+k).apply(); icons.remove(k); layoutDesk(); }},
          new Runnable(){ public void run(){ toggleHiddenApp(k); }},
          new Runnable(){ public void run(){ startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + r.activityInfo.packageName))); }},
          uninstallAct
        },
        Gravity.CENTER, 0, 0
      );
    } else {
      showMacPopover(
        name(r),
        new String[]{"Pin / Unpin from Dock","Set Custom Icon (Image)", hideLabel, "App Info", "Uninstall App"},
        new int[]{4},
        new Runnable[]{
          new Runnable(){ public void run(){ toggleDock(k); }},
          new Runnable(){ public void run(){ pendingIconKey = k; startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"), REQ_ICON); }},
          new Runnable(){ public void run(){ toggleHiddenApp(k); }},
          new Runnable(){ public void run(){ startActivity(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + r.activityInfo.packageName))); }},
          uninstallAct
        },
        Gravity.CENTER, 0, 0
      );
    }
  }

  void toggleDock(String k){
    Set<String> s = sp.getStringSet("dock", null);
    if(s == null){ s = new HashSet<String>(); s.addAll(defaults()); }
    else s = new HashSet<String>(s);
    if(!s.remove(k)) s.add(k);
    sp.edit().putStringSet("dock", s).apply(); layoutDesk();
  }

  // ===== macOS LAUNCHPAD & DOWNLOADS ICONS =====

  Bitmap gridIcon(){
    int s = dp(64); Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888); Canvas c = new Canvas(b);
    Path clip = new Path(); clip.addRoundRect(new RectF(0, 0, s, s), s*.225f, s*.225f, Path.Direction.CW); c.clipPath(clip);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setShader(new LinearGradient(0, 0, 0, s, 0xfff8f9fc, 0xffcfd5e0, Shader.TileMode.CLAMP)); c.drawRect(0, 0, s, s, p); p.setShader(null);
    p.setColor(0x55ffffff); c.drawRoundRect(new RectF(s*0.09f, s*0.09f, s*0.91f, s*0.91f), s*0.16f, s*0.16f, p);
    int[] topCol = {0xff52c4ff,0xff6ef07f,0xffff5e7e, 0xffffc82c,0xff35a8ff,0xffa675ff, 0xffff6647,0xff5be0b5,0xff8e95a3};
    int[] botCol = {0xff007aff,0xff24c93d,0xffe61938, 0xffff9500,0xff0058d6,0xff5856d6, 0xffd9261c,0xff1ca883,0xff585d66};
    float cell = s*0.175f, gap = s*0.068f, start = s*0.165f;
    for(int k = 0; k < 9; k++){
      float x = start + (cell + gap) * (k % 3), y = start + (cell + gap) * (k / 3);
      p.setShader(null); p.setColor(0x28000000);
      c.drawRoundRect(new RectF(x, y + s*0.015f, x + cell, y + cell + s*0.015f), cell*0.28f, cell*0.28f, p);
      p.setShader(new LinearGradient(x, y, x, y + cell, topCol[k], botCol[k], Shader.TileMode.CLAMP));
      c.drawRoundRect(new RectF(x, y, x + cell, y + cell), cell*0.28f, cell*0.28f, p);
    }
    p.setShader(null); finishMacIcon(c, s); return b;
  }

  Bitmap downloadsIcon(){
    int s = dp(64); Bitmap b = Bitmap.createBitmap(s, s, Bitmap.Config.ARGB_8888); Canvas c = new Canvas(b);
    Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
    p.setShader(new LinearGradient(0, s*0.12f, 0, s*0.50f, 0xff48b4f7, 0xff268ce8, Shader.TileMode.CLAMP));
    c.drawRoundRect(new RectF(s*0.06f, s*0.14f, s*0.46f, s*0.44f), s*0.09f, s*0.09f, p);
    c.drawRoundRect(new RectF(s*0.06f, s*0.22f, s*0.94f, s*0.86f), s*0.11f, s*0.11f, p);
    p.setShader(new LinearGradient(0, s*0.28f, 0, s*0.88f, 0xff7cd4ff, 0xff248ef0, Shader.TileMode.CLAMP));
    c.drawRoundRect(new RectF(s*0.06f, s*0.28f, s*0.94f, s*0.88f), s*0.11f, s*0.11f, p); p.setShader(null);
    p.setColor(0x66ffffff); c.drawRect(s*0.12f, s*0.29f, s*0.88f, s*0.315f, p);
    p.setColor(0x550b4d91); p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(s*0.045f);
    c.drawCircle(s*0.50f, s*0.58f, s*0.17f, p);
    p.setStrokeCap(Paint.Cap.ROUND); p.setStrokeJoin(Paint.Join.ROUND);
    c.drawLine(s*0.50f, s*0.48f, s*0.50f, s*0.66f, p);
    Path ar = new Path(); ar.moveTo(s*0.42f, s*0.59f); ar.lineTo(s*0.50f, s*0.67f); ar.lineTo(s*0.58f, s*0.59f);
    c.drawPath(ar, p); return b;
  }

  List<String> defaults(){
    List<String> out = new ArrayList<String>();
    for(String want : new String[]{"dialer","messag","whatsapp","chrome","camera","photos","youtube","music","settings"})
      for(ResolveInfo r : apps) if(r.activityInfo.packageName.contains(want)){ out.add(key(r)); break; }
    return out;
  }

  void time(){
    Date d = new Date();
    int bat = ((BatteryManager)getSystemService(BATTERY_SERVICE)).getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY);
    if(batIconView != null) batIconView.setImageBitmap(batteryBarIcon(bat, dp(22), dp(14)));
    if(barDate != null){
      String t = android.text.format.DateFormat.getTimeFormat(this).format(d);
      barDate.setText(isLand() ? (new SimpleDateFormat("EEE MMM d  ", Locale.US).format(d) + t) : t);
    }
  }

  void bounce(final View v){
    v.animate().translationY(-dp(10)).setDuration(110).setInterpolator(new DecelerateInterpolator())
      .withEndAction(new Runnable(){
        public void run(){ v.animate().translationY(0).setDuration(200).setInterpolator(new OvershootInterpolator(1.6f)).start(); }
      }).start();
  }

  void launchApp(ResolveInfo r){
    String k = key(r);
    recents.remove(k); recents.add(0, k);
    if(recents.size() > 12) recents.remove(recents.size() - 1);
    try{
      startActivity(new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        .setClassName(r.activityInfo.packageName, r.activityInfo.name).addFlags(0x10200000));
    }catch(Exception e){}
  }

  View cell(final ResolveInfo r, boolean label){
    LinearLayout v = new LinearLayout(this); v.setOrientation(1); v.setGravity(Gravity.CENTER_HORIZONTAL);
    int z = label ? (isLand() ? dp(50) : dp(58)) : dp(ds);
    ImageView i = new ImageView(this); i.setScaleType(ImageView.ScaleType.FIT_CENTER);
    i.setImageBitmap(icon(r)); v.addView(i, z, z);
    if(label){
      TextView t = uiText(name(r), isLand() ? 11 : 12, isDarkUi());
      t.setSingleLine(); t.setEllipsize(TextUtils.TruncateAt.END);
      t.setGravity(1); t.setPadding(0, dp(4), 0, 0);
      v.addView(t, -1, -2); v.setPadding(dp(4), dp(10), dp(4), dp(10));
    } else if(recents.contains(key(r))){
      View dot = new View(this);
      GradientDrawable gd = new GradientDrawable(); gd.setShape(GradientDrawable.OVAL); gd.setColor(0xd8ffffff);
      dot.setBackground(gd);
      LinearLayout.LayoutParams dlp = new LinearLayout.LayoutParams(dp(4), dp(4)); dlp.topMargin = dp(2);
      v.addView(dot, dlp);
    }
    v.setOnClickListener(new View.OnClickListener(){ public void onClick(View x){ bounce(x); launchApp(r); }});
    v.setOnLongClickListener(new View.OnLongClickListener(){ public boolean onLongClick(View x){ options(r); return true; }});
    return v;
  }

  void go(Intent i){ try{ startActivity(i); }catch(Exception e){ Toast.makeText(this, "Not available", Toast.LENGTH_SHORT).show(); } }

  // ===== MENU BAR DROPDOWNS =====

  void menu(final int id, View v){
    boolean macOn = sp.getBoolean("mac_icons", true);
    boolean dark = isDarkUi();
    String[][] all = {
      {"About Glass Desk","System Settings...","Widget Gallery & Theme...","Add App Widget...","Change Wallpaper...","Default Wallpaper",
        dark ? "Switch to Light Mode" : "Switch to Dark Mode",
        isLiquidGlass() ? "Glass: Liquid (Switch to Frosted)" : "Glass: Frosted (Switch to Liquid)",
        macOn ? "Icons: macOS (Switch to Default)" : "Icons: Default (Switch to macOS)",
        "Set as Default Launcher"},
      {"Open Applications","Spotlight Search"},
      {"Add Photo Widget","Add Music Widget","Add Clock Widget","Add Note Widget"},
      {"Widget Gallery & Theme...","Add App Widget...","Reset Widget Positions","Show / Hide All Widgets"},
      {"Downloads","Photos","Web Browser"},
      {"Close All Windows"},
      {"macOS Gestures Help"}
    };
    int[] a = new int[2]; v.getLocationInWindow(a);
    final int idx = Math.min(id, all.length - 1);
    final int xPos = Math.max(dp(8), Math.min(a[0], root.getWidth() - dp(256)));
    Runnable[] acts = new Runnable[all[idx].length];
    for(int k = 0; k < all[idx].length; k++){
      final int n = k; acts[k] = new Runnable(){ public void run(){ pick(idx, n); }};
    }
    showMacPopover(null, all[idx], null, acts, Gravity.TOP | Gravity.LEFT, xPos, dp(30));
  }

  void pick(int id, int k){
    if(id == 0){
      if(k == 0) openAboutMac();
      if(k == 1) go(new Intent(Settings.ACTION_SETTINGS));
      if(k == 2) openWidgetGallery();
      if(k == 3) openAppWidgetPicker();
      if(k == 4) startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"), REQ_WALL);
      if(k == 5){ sp.edit().remove("wall").apply(); build(); }
      if(k == 6){ sp.edit().putBoolean("dark_ui", !isDarkUi()).apply(); layoutDesk(); }
      if(k == 7){ sp.edit().putBoolean("liquid_glass", !isLiquidGlass()).apply(); layoutDesk(); }
      if(k == 8){ boolean next = !sp.getBoolean("mac_icons", true); sp.edit().putBoolean("mac_icons", next).apply(); icons.clear(); build(); }
      if(k == 9) go(new Intent(Settings.ACTION_HOME_SETTINGS));
    }
    if(id == 1){ if(k == 0) openPad(); else openSpotlight(); }
    if(id == 2){
      if(k == 0){ String nid = addWidgetInstance("photo"); layoutDesk(); openSingleWidgetSettings(nid, "photo"); }
      if(k == 1){ addWidgetInstance("music"); layoutDesk(); Toast.makeText(this, "Music widget added!", Toast.LENGTH_SHORT).show(); }
      if(k == 2){ String nid = addWidgetInstance("clock"); layoutDesk(); openSingleWidgetSettings(nid, "clock"); }
      if(k == 3){ String nid = addWidgetInstance("note"); layoutDesk(); openSingleWidgetSettings(nid, "note"); }
    }
    if(id == 3){
      if(k == 0) openWidgetGallery();
      if(k == 1) openAppWidgetPicker();
      if(k == 2){ resetWidgetLayout(); layoutDesk(); }
      if(k == 3){ sp.edit().putBoolean("hide", !sp.getBoolean("hide", false)).apply(); build(); }
    }
    if(id == 4){
      if(k == 0) go(new Intent(DownloadManager.ACTION_VIEW_DOWNLOADS));
      if(k == 1) go(new Intent(Intent.ACTION_VIEW).setType("image/*"));
      if(k == 2) go(new Intent(Intent.ACTION_VIEW, Uri.parse("https://google.com")));
    }
    if(id == 5) closeAllOverlays();
    if(id == 6) openTipsWindow();
  }

  void openTipsWindow(){
    closeAllOverlays();
    boolean dark = isDarkUi();
    final int w = isLand() ? dp(360) : root.getWidth() - dp(36);
    Glass g = new Glass(20); g.tint = sheetTint(); g.strokeColor = sheetStroke();
    g.setOrientation(1); g.setClickable(true);
    g.addView(macTitleBar("Glass Desk Gestures", new Runnable(){ public void run(){ closeAllOverlays(); }}));
    TextView msg = uiText(
      "• Swipe down on home screen: Nothing OS Control Center / Notifications\n\n"
      + "• Swipe up on home screen: Applications\n\n"
      + "• Press & hold any widget: Move or open its individual Settings\n\n"
      + "• Press & hold bottom-right corner of a widget: Resize\n\n"
      + "• Long-press any app: Hide App, Pin to Dock, or Set Custom Icon",
      13f, dark);
    msg.setPadding(dp(18), dp(6), dp(18), dp(14));
    g.addView(msg);
    LinearLayout foot = new LinearLayout(this); foot.setGravity(Gravity.RIGHT); foot.setPadding(dp(16), 0, dp(16), dp(14));
    foot.addView(macPillButton("Got it", true, new View.OnClickListener(){ public void onClick(View v){ closeAllOverlays(); }}));
    g.addView(foot);
    modal = g; root.addView(g, new FrameLayout.LayoutParams(w, -2, Gravity.CENTER));
    animateIn(g);
  }

  // ===== macOS SPOTLIGHT SEARCH (respects Hidden Apps) =====

  void openSpotlight(){
    closeAllOverlays();
    final boolean dark = isDarkUi();
    final int w = isLand() ? dp(460) : root.getWidth() - dp(28);
    Glass g = new Glass(20); g.tint = sheetTint(); g.strokeColor = sheetStroke();
    g.setOrientation(1); g.setClickable(true); g.setPadding(dp(14), dp(12), dp(14), dp(12));

    LinearLayout bar = new LinearLayout(this); bar.setGravity(Gravity.CENTER_VERTICAL);
    TextView ico = uiText("⌕", 22, dark); ico.setAlpha(0.7f); bar.addView(ico, dp(30), -2);
    final EditText et = new EditText(this);
    et.setHint("Spotlight Search"); et.setSingleLine(); et.setTextSize(17);
    et.setTextColor(dark ? Color.WHITE : 0xff1d1d1f);
    et.setHintTextColor(dark ? 0x88ffffff : 0xff8e8e93); et.setBackground(null);
    bar.addView(et, new LinearLayout.LayoutParams(0, -2, 1));
    g.addView(bar);

    final LinearLayout resBox = new LinearLayout(this); resBox.setOrientation(1);
    ScrollView sv = new ScrollView(this); sv.addView(resBox);
    g.addView(sv, new LinearLayout.LayoutParams(-1, dp(240)));

    et.addTextChangedListener(new TextWatcher(){
      public void beforeTextChanged(CharSequence a, int b, int c, int d){} public void afterTextChanged(Editable e){}
      public void onTextChanged(CharSequence q, int a, int b, int c){
        resBox.removeAllViews();
        String s = q.toString().trim().toLowerCase(Locale.US);
        if(s.length() == 0) return;
        int added = 0;
        for(final ResolveInfo r : apps){
          if(isAppHidden(key(r))) continue;
          if(name(r).toLowerCase(Locale.US).contains(s)){
            LinearLayout row = new LinearLayout(Main.this); row.setGravity(Gravity.CENTER_VERTICAL);
            row.setPadding(dp(6), dp(7), dp(6), dp(7));
            ImageView iv = new ImageView(Main.this); iv.setImageBitmap(icon(r));
            row.addView(iv, dp(34), dp(34)); row.addView(uiText("   " + name(r), 14.5f, dark));
            row.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ closeAllOverlays(); launchApp(r); }});
            resBox.addView(row);
            if(++added >= 8) break;
          }
        }
        final String query = q.toString().trim();
        TextView web = uiText("Search Web for \"" + query + "\"", 13.5f, dark);
        web.setTextColor(0xff007aff); web.setPadding(dp(8), dp(10), dp(8), dp(6));
        web.setOnClickListener(new View.OnClickListener(){
          public void onClick(View v){ closeAllOverlays(); go(new Intent(Intent.ACTION_VIEW, Uri.parse("https://www.google.com/search?q=" + Uri.encode(query)))); }
        });
        resBox.addView(web);
      }
    });

    FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(w, -2, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
    lp.topMargin = dp(isLand() ? 56 : 92); spot = g; root.addView(g, lp); animateIn(g); et.requestFocus();
  }

  // ===== AUTHENTIC macOS CONTROL CENTER =====

  LinearLayout ccModule(boolean dark, float radiusDp, int customBg){
    LinearLayout l = new LinearLayout(this);
    GradientDrawable gd = new GradientDrawable(); gd.setCornerRadius(dp(radiusDp));
    gd.setColor(customBg != 0 ? customBg : (dark ? 0x2cffffff : 0xbbffffff));
    gd.setStroke(dp(1), dark ? 0x26ffffff : 0x66ffffff); l.setBackground(gd); return l;
  }

  void control(){
    if(cc != null){ closeAllOverlays(); return; }
    closeAllOverlays();
    final boolean dark = isDarkUi();
    Glass g = new Glass(26); g.tint = dark ? 0xc8181b24 : 0xbceef2f8; g.strokeColor = dark ? 0x38ffffff : 0x88ffffff;
    g.setOrientation(1); g.setClickable(true); g.setPadding(dp(12), dp(12), dp(12), dp(12));
    int panelW = dp(272);

    LinearLayout r1 = new LinearLayout(this);
    LinearLayout wifiPill = ccModule(dark, 24, 0); wifiPill.setGravity(Gravity.CENTER_VERTICAL); wifiPill.setPadding(dp(8), dp(8), dp(12), dp(8));
    ImageView wBadge = new ImageView(this); wBadge.setImageBitmap(wifiBarIcon(dp(16), Color.WHITE));
    GradientDrawable wbBg = new GradientDrawable(); wbBg.setShape(GradientDrawable.OVAL); wbBg.setColor(0xff007aff);
    wBadge.setBackground(wbBg); wBadge.setPadding(dp(8), dp(8), dp(8), dp(8)); wifiPill.addView(wBadge, dp(34), dp(34));
    LinearLayout wTxt = new LinearLayout(this); wTxt.setOrientation(1); wTxt.setPadding(dp(9), 0, 0, 0);
    TextView wT1 = uiText("Wi-Fi", 12.5f, dark); wT1.setTypeface(Typeface.DEFAULT_BOLD); wTxt.addView(wT1);
    TextView wT2 = uiText("Connected", 10.5f, dark); wT2.setAlpha(0.65f); wTxt.addView(wT2); wifiPill.addView(wTxt);
    wifiPill.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ go(new Intent(Settings.ACTION_WIFI_SETTINGS)); }});
    r1.addView(wifiPill, new LinearLayout.LayoutParams(0, dp(52), 1.25f));

    LinearLayout btPill = ccModule(dark, 24, 0); btPill.setGravity(Gravity.CENTER_VERTICAL); btPill.setPadding(dp(8), dp(8), dp(10), dp(8));
    ImageView bBadge = new ImageView(this); bBadge.setImageBitmap(btIcon(dp(16), Color.WHITE));
    GradientDrawable bbBg = new GradientDrawable(); bbBg.setShape(GradientDrawable.OVAL); bbBg.setColor(0xff007aff);
    bBadge.setBackground(bbBg); bBadge.setPadding(dp(8), dp(8), dp(8), dp(8)); btPill.addView(bBadge, dp(34), dp(34));
    TextView btTv = uiText("  Bluetooth", 12f, dark); btTv.setTypeface(Typeface.DEFAULT_BOLD); btPill.addView(btTv);
    btPill.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ go(new Intent(Settings.ACTION_BLUETOOTH_SETTINGS)); }});
    LinearLayout.LayoutParams r1b = new LinearLayout.LayoutParams(0, dp(52), 1f); r1b.leftMargin = dp(8);
    r1.addView(btPill, r1b); g.addView(r1, new LinearLayout.LayoutParams(panelW, -2));

    LinearLayout dispMod = ccModule(dark, 20, 0); dispMod.setOrientation(1); dispMod.setPadding(dp(12), dp(9), dp(12), dp(11));
    LinearLayout dispHdr = new LinearLayout(this); dispHdr.setGravity(Gravity.CENTER_VERTICAL);
    TextView dLbl = uiText("Display", 11.5f, dark); dLbl.setTypeface(Typeface.DEFAULT_BOLD);
    dispHdr.addView(dLbl, new LinearLayout.LayoutParams(0, -2, 1));
    boolean canWrite = Build.VERSION.SDK_INT < 23 || Settings.System.canWrite(this);
    TextView dPerm = uiText(canWrite ? "System Sync" : "Grant Access ↗", 10f, dark); dPerm.setAlpha(0.6f);
    dPerm.setOnClickListener(new View.OnClickListener(){
      public void onClick(View v){
        if(Build.VERSION.SDK_INT >= 23 && !Settings.System.canWrite(Main.this)){
          go(new Intent(Settings.ACTION_MANAGE_WRITE_SETTINGS, Uri.parse("package:" + getPackageName())));
        } else { go(new Intent(Settings.ACTION_DISPLAY_SETTINGS)); }
      }
    });
    dispHdr.addView(dPerm); dispMod.addView(dispHdr);
    MacSlider brightSlider = new MacSlider(getCurrentBrightness(), true, dark, new SliderListener(){
      public void onChanged(float f){ setBrightnessValue(f); }
    });
    LinearLayout.LayoutParams bsLp = new LinearLayout.LayoutParams(-1, dp(24)); bsLp.topMargin = dp(7);
    dispMod.addView(brightSlider, bsLp);
    LinearLayout.LayoutParams dmLp = new LinearLayout.LayoutParams(panelW, -2); dmLp.topMargin = dp(8); g.addView(dispMod, dmLp);

    LinearLayout soundMod = ccModule(dark, 20, 0); soundMod.setOrientation(1); soundMod.setPadding(dp(12), dp(9), dp(12), dp(11));
    TextView sLbl = uiText("Sound", 11.5f, dark); sLbl.setTypeface(Typeface.DEFAULT_BOLD); soundMod.addView(sLbl);
    final android.media.AudioManager am = (android.media.AudioManager)getSystemService(AUDIO_SERVICE);
    final int maxVol = Math.max(1, am.getStreamMaxVolume(3));
    MacSlider soundSlider = new MacSlider((float)am.getStreamVolume(3) / maxVol, false, dark, new SliderListener(){
      public void onChanged(float f){ am.setStreamVolume(3, Math.round(f * maxVol), 0); }
    });
    LinearLayout.LayoutParams ssLp = new LinearLayout.LayoutParams(-1, dp(24)); ssLp.topMargin = dp(7);
    soundMod.addView(soundSlider, ssLp);
    LinearLayout.LayoutParams smLp = new LinearLayout.LayoutParams(panelW, -2); smLp.topMargin = dp(8); g.addView(soundMod, smLp);

    LinearLayout r4 = new LinearLayout(this);
    LinearLayout modePill = ccModule(dark, 22, dark ? 0xff5856d6 : 0);
    modePill.setGravity(Gravity.CENTER_VERTICAL); modePill.setPadding(dp(10), dp(8), dp(10), dp(8));
    TextView mIco = uiText(dark ? "☾" : "☀", 16f, dark); if(dark) mIco.setTextColor(Color.WHITE); modePill.addView(mIco);
    LinearLayout mCol = new LinearLayout(this); mCol.setOrientation(1); mCol.setPadding(dp(8), 0, 0, 0);
    TextView mT1 = uiText("Appearance", 11.5f, dark); mT1.setTypeface(Typeface.DEFAULT_BOLD);
    TextView mT2 = uiText(dark ? "Dark Mode" : "Light Mode", 10f, dark); mT2.setAlpha(0.75f);
    if(dark){ mT1.setTextColor(Color.WHITE); mT2.setTextColor(Color.WHITE); }
    mCol.addView(mT1); mCol.addView(mT2); modePill.addView(mCol);
    modePill.setOnClickListener(new View.OnClickListener(){
      public void onClick(View v){ sp.edit().putBoolean("dark_ui", !dark).apply(); closeAllOverlays(); control(); }
    });
    r4.addView(modePill, new LinearLayout.LayoutParams(0, dp(48), 1.15f));

    LinearLayout torchPill = ccModule(dark, 22, torch ? 0xff007aff : 0); torchPill.setGravity(Gravity.CENTER);
    TextView tTv = uiText(torch ? "Torch On" : "Torch", 12f, dark); tTv.setTypeface(Typeface.DEFAULT_BOLD);
    if(torch) tTv.setTextColor(Color.WHITE); torchPill.addView(tTv);
    torchPill.setOnClickListener(new View.OnClickListener(){
      public void onClick(View v){
        try{
          android.hardware.camera2.CameraManager m = (android.hardware.camera2.CameraManager)getSystemService(CAMERA_SERVICE);
          m.setTorchMode(m.getCameraIdList()[0], !torch); torch = !torch; closeAllOverlays(); control();
        }catch(Exception e){}
      }
    });
    LinearLayout.LayoutParams tpLp = new LinearLayout.LayoutParams(0, dp(48), 0.85f); tpLp.leftMargin = dp(8);
    r4.addView(torchPill, tpLp);
    LinearLayout.LayoutParams r4p = new LinearLayout.LayoutParams(panelW, -2); r4p.topMargin = dp(8); g.addView(r4, r4p);

    LinearLayout editPill = ccModule(dark, 18, 0); editPill.setGravity(Gravity.CENTER);
    TextView eTv = uiText("Widget Gallery & Theme", 12f, dark); eTv.setTypeface(Typeface.DEFAULT_BOLD); editPill.addView(eTv);
    editPill.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ openWidgetGallery(); }});
    LinearLayout.LayoutParams epLp = new LinearLayout.LayoutParams(panelW, dp(38)); epLp.topMargin = dp(8); g.addView(editPill, epLp);

    FrameLayout.LayoutParams f = new FrameLayout.LayoutParams(-2, -2, Gravity.TOP | Gravity.RIGHT);
    f.topMargin = dp(34); f.rightMargin = dp(12); cc = g; root.addView(g, f); animateIn(g);
  }

  void openAboutMac(){
    closeAllOverlays();
    boolean dark = isDarkUi();
    Glass g = new Glass(20); g.tint = sheetTint(); g.strokeColor = sheetStroke();
    g.setOrientation(1); g.setClickable(true);
    g.addView(macTitleBar("About Glass Desk", new Runnable(){ public void run(){ closeAllOverlays(); }}));
    LinearLayout body = new LinearLayout(this); body.setOrientation(1); body.setPadding(dp(20), dp(4), dp(20), dp(20));
    TextView title = uiText("Glass Desk", 24, dark); title.setTypeface(Typeface.DEFAULT_BOLD); title.setGravity(Gravity.CENTER); body.addView(title, -1, -2);
    TextView sub = uiText("Glass Desk 2.5  •  macOS Tahoe UI", 12, dark); sub.setAlpha(0.65f); sub.setGravity(Gravity.CENTER);
    sub.setPadding(0, dp(2), 0, dp(14)); body.addView(sub, -1, -2);
    ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
    ((ActivityManager)getSystemService(ACTIVITY_SERVICE)).getMemoryInfo(mi);
    long ramGb = Math.max(1, Math.round(mi.totalMem / 1073741824.0));
    TextView spTv = uiText("Device:  " + Build.MANUFACTURER + " " + Build.MODEL + "\nMemory:  " + ramGb + " GB\nAndroid:  " + Build.VERSION.RELEASE + "\nDisplay:  " + root.getWidth() + " × " + root.getHeight(), 12.5f, dark);
    spTv.setLineSpacing(dp(5), 1f); body.addView(spTv); g.addView(body);
    modal = g; root.addView(g, new FrameLayout.LayoutParams(dp(280), -2, Gravity.CENTER)); animateIn(g);
  }

  protected void onActivityResult(int q, int res, Intent i){
    if(q == REQ_BIND_WIDGET){
      if(res == RESULT_OK && pendingWidgetId != -1) configureOrFinishWidget(pendingWidgetId, pendingWidgetInfo);
      else if(pendingWidgetId != -1){ try{ awh.deleteAppWidgetId(pendingWidgetId); }catch(Exception e){} pendingWidgetId = -1; pendingWidgetInfo = null; }
      return;
    }
    if(q == REQ_CONFIG_WIDGET){
      if(res == RESULT_OK && pendingWidgetId != -1) saveAppWidgetId(pendingWidgetId);
      else if(pendingWidgetId != -1){ try{ awh.deleteAppWidgetId(pendingWidgetId); }catch(Exception e){} pendingWidgetId = -1; pendingWidgetInfo = null; }
      return;
    }
    if(res != RESULT_OK || i == null || i.getData() == null) return;
    if(q == REQ_WALL){
      try{ getContentResolver().takePersistableUriPermission(i.getData(), Intent.FLAG_GRANT_READ_URI_PERMISSION); }catch(Exception e){}
      sp.edit().putString("wall", i.getData().toString()).apply(); build();
    } else if(q == REQ_ICON && pendingIconKey != null){
      try{
        InputStream in = getContentResolver().openInputStream(i.getData());
        Bitmap raw = BitmapFactory.decodeStream(in); if(in != null) in.close();
        if(raw != null){
          Bitmap cropped = maskSquircle(raw, 256);
          String fn = "cicon_" + Math.abs(pendingIconKey.hashCode()) + ".png";
          File out = new File(getFilesDir(), fn);
          FileOutputStream fos = new FileOutputStream(out); cropped.compress(Bitmap.CompressFormat.PNG, 100, fos); fos.close();
          sp.edit().putString("cicon_" + pendingIconKey, fn).apply(); icons.remove(pendingIconKey);
          Toast.makeText(this, "Custom icon applied", Toast.LENGTH_SHORT).show(); build();
        }
      }catch(Exception e){ Toast.makeText(this, "Could not load image", Toast.LENGTH_SHORT).show(); }
      pendingIconKey = null;
    } else if(q == REQ_PHOTO_WIDGET && pendingPhotoWid != null){
      String wid = pendingPhotoWid; pendingPhotoWid = null;
      addPhotoToWidget(wid, i.getData());
      layoutDesk();
      openSingleWidgetSettings(wid, "photo");
    }
  }

  void animateIn(View v){
    v.setAlpha(0f); v.setScaleX(0.94f); v.setScaleY(0.94f);
    v.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(160).setInterpolator(new DecelerateInterpolator()).start();
  }

  boolean hasOverlay(){ return cc != null || pad != null || spot != null || modal != null; }
  void closeAllOverlays(){
    if(cc != null){ root.removeView(cc); cc = null; }
    if(pad != null){ root.removeView(pad); pad = null; }
    if(spot != null){ root.removeView(spot); spot = null; }
    if(modal != null){ root.removeView(modal); modal = null; }
  }

  View dot(int color){
    View v = new View(this); GradientDrawable d = new GradientDrawable(); d.setShape(1); d.setColor(color); v.setBackground(d); return v;
  }

  // ===== macOS FINDER / APPLICATIONS FLOATING WINDOW (with Hidden Apps Section) =====

  void openPad(){
    closeAllOverlays();
    final boolean dark = isDarkUi();
    final boolean land = root.getWidth() > root.getHeight();
    final int w = land ? (int)(root.getWidth() * .74f) : root.getWidth() - dp(16);
    final int ht = land ? root.getHeight() - dp(116) : (int)(root.getHeight() * .72f);
    final Glass g = new Glass(20); g.tint = sheetTint(); g.strokeColor = sheetStroke();
    g.setOrientation(1); g.setClickable(true);

    LinearLayout title = new LinearLayout(this); title.setGravity(Gravity.CENTER_VERTICAL); title.setPadding(dp(12), 0, dp(12), 0);
    int[] col = {0xffff5f57, 0xfffebc2e, 0xff28c840};
    for(int k = 0; k < 3; k++){
      View d = dot(col[k]); final boolean max = k == 2;
      d.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){
        if(!max){ closeAllOverlays(); return; }
        ViewGroup.LayoutParams p = g.getLayoutParams(); boolean big = p.width == -1;
        p.width = big ? w : -1; p.height = big ? ht : -1; g.setTranslationX(0); g.setTranslationY(0); g.setLayoutParams(p);
      }});
      LinearLayout.LayoutParams l = new LinearLayout.LayoutParams(dp(12), dp(12)); l.rightMargin = dp(7); title.addView(d, l);
    }
    final TextView tt = uiText("  Applications", 14, dark); tt.setTypeface(Typeface.DEFAULT_BOLD);
    title.addView(tt, new LinearLayout.LayoutParams(0, -2, 1));

    EditText s = new EditText(this); s.setHint("Search"); s.setSingleLine(); s.setTextSize(13);
    s.setTextColor(dark ? Color.WHITE : 0xff1d1d1f); s.setHintTextColor(dark ? 0x88ffffff : 0xff888888);
    GradientDrawable sbg = new GradientDrawable(); sbg.setCornerRadius(dp(10)); sbg.setColor(dark ? 0x1cffffff : 0x12000000);
    s.setBackground(sbg); s.setPadding(dp(10), dp(5), dp(10), dp(5)); title.addView(s, dp(136), -2);

    title.setOnTouchListener(new View.OnTouchListener(){
      float x, y;
      public boolean onTouch(View v, MotionEvent e){
        if(e.getAction() == 0){ x = e.getRawX() - g.getTranslationX(); y = e.getRawY() - g.getTranslationY(); }
        if(e.getAction() == 2){ g.setTranslationX(e.getRawX() - x); g.setTranslationY(e.getRawY() - y); }
        return true;
      }});
    g.addView(title, -1, dp(46));

    final List<ResolveInfo> shown = new ArrayList<ResolveInfo>();
    for(ResolveInfo r : apps) if(!isAppHidden(key(r))) shown.add(r);
    final int[] activeTab = new int[]{0}; // 0=All, 1=Recents, 2=Dock, 3=Hidden

    final BaseAdapter ad = new BaseAdapter(){
      public int getCount(){ return shown.size(); }
      public Object getItem(int i){ return shown.get(i); }
      public long getItemId(int i){ return i; }
      public View getView(int i, View c, ViewGroup p){ return cell(shown.get(i), true); }
    };

    final Runnable[] tabLoaders = new Runnable[]{
      new Runnable(){ public void run(){
        activeTab[0] = 0; tt.setText("  Applications"); shown.clear();
        for(ResolveInfo r : apps) if(!isAppHidden(key(r))) shown.add(r);
        ad.notifyDataSetChanged();
      }},
      new Runnable(){ public void run(){
        activeTab[0] = 1; tt.setText("  Recents"); shown.clear();
        for(String rk : recents) if(!isAppHidden(rk)) for(ResolveInfo r : apps) if(key(r).equals(rk)){ shown.add(r); break; }
        ad.notifyDataSetChanged();
      }},
      new Runnable(){ public void run(){
        activeTab[0] = 2; tt.setText("  Dock Apps"); shown.clear();
        Set<String> dk = sp.getStringSet("dock", null); if(dk == null) dk = new HashSet<String>(defaults());
        for(ResolveInfo r : apps) if(dk.contains(key(r)) && !isAppHidden(key(r))) shown.add(r);
        ad.notifyDataSetChanged();
      }},
      new Runnable(){ public void run(){
        activeTab[0] = 3; tt.setText("  Hidden Apps"); shown.clear();
        for(ResolveInfo r : apps) if(isAppHidden(key(r))) shown.add(r);
        ad.notifyDataSetChanged();
        if(shown.size() == 0) Toast.makeText(Main.this, "No hidden apps. Long-press any app to hide it.", Toast.LENGTH_SHORT).show();
      }},
      new Runnable(){ public void run(){ go(new Intent(DownloadManager.ACTION_VIEW_DOWNLOADS)); }}
    };

    HorizontalScrollView catScroll = new HorizontalScrollView(this); catScroll.setHorizontalScrollBarEnabled(false);
    LinearLayout catRow = new LinearLayout(this); catRow.setPadding(dp(12), 0, dp(12), dp(8));
    String[] cats = {"All Apps", "Recents", "Dock", "Hidden", "Downloads"};
    for(int cIdx = 0; cIdx < cats.length; cIdx++){
      final int cid = cIdx;
      TextView pill = uiText(cats[cIdx], 12f, dark);
      GradientDrawable pbg = new GradientDrawable(); pbg.setCornerRadius(dp(14)); pbg.setColor(dark ? 0x20ffffff : 0x14000000);
      pill.setBackground(pbg); pill.setPadding(dp(12), dp(5), dp(12), dp(5));
      pill.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ tabLoaders[cid].run(); }});
      LinearLayout.LayoutParams clp = new LinearLayout.LayoutParams(-2, -2); if(cIdx > 0) clp.leftMargin = dp(8);
      catRow.addView(pill, clp);
    }
    catScroll.addView(catRow); g.addView(catScroll, -1, -2);

    LinearLayout body = new LinearLayout(this); body.setOrientation(LinearLayout.HORIZONTAL);
    if(land){
      LinearLayout side = new LinearLayout(this); side.setOrientation(1);
      side.setBackgroundColor(dark ? 0x18ffffff : 0x10000000); side.setPadding(dp(10), dp(10), dp(10), dp(10));
      TextView fav = uiText("Favourites", 11, dark); fav.setAlpha(0.55f); fav.setTypeface(Typeface.DEFAULT_BOLD);
      fav.setPadding(dp(8), 0, 0, dp(6)); side.addView(fav);
      String[] tabs = {"Applications", "Recents", "Dock Apps", "Hidden Apps", "Downloads"};
      for(int t = 0; t < tabs.length; t++){
        final int tabId = t;
        TextView tv = uiText(tabs[t], 13, dark); tv.setPadding(dp(10), dp(8), dp(10), dp(8));
        tv.setOnClickListener(new View.OnClickListener(){ public void onClick(View v){ tabLoaders[tabId].run(); }});
        side.addView(tv, -1, -2);
      }
      body.addView(side, dp(138), -1);
    }

    final GridView gv = new GridView(this);
    gv.setNumColumns(land ? Math.max(4, (w - dp(138)) / dp(90)) : 4);
    gv.setVerticalSpacing(dp(6)); gv.setPadding(dp(8), dp(4), dp(8), dp(10)); gv.setClipToPadding(false);
    gv.setAdapter(ad);
    body.addView(gv, new LinearLayout.LayoutParams(0, -1, 1));
    g.addView(body, -1, -1);

    s.addTextChangedListener(new TextWatcher(){
      public void beforeTextChanged(CharSequence a, int b, int c, int d){} public void afterTextChanged(Editable e){}
      public void onTextChanged(CharSequence q, int a, int b, int c){
        String qs = q.toString().toLowerCase(Locale.US);
        shown.clear();
        for(ResolveInfo r : apps){
          boolean hid = isAppHidden(key(r));
          if(activeTab[0] == 3 ? !hid : hid) continue;
          if(name(r).toLowerCase(Locale.US).contains(qs)) shown.add(r);
        }
        ad.notifyDataSetChanged();
      }});

    FrameLayout.LayoutParams f = new FrameLayout.LayoutParams(w, ht, Gravity.CENTER_HORIZONTAL | Gravity.TOP);
    f.topMargin = dp(38); pad = g; root.addView(g, f); animateIn(g);
  }
}
EOF

ecj -source 1.7 -target 1.7 -nowarn -bootclasspath "$JAR" -d out MediaListener.java Main.java
dx --dex --output=classes.dex out
aapt2 compile --dir res -o res.zip
aapt2 link -o base.apk -I "$JAR" --manifest AndroidManifest.xml res.zip
zip -qj base.apk classes.dex
[ -f key.jks ] || keytool -genkeypair -keystore key.jks -storepass android -keypass android -alias k -keyalg RSA -keysize 2048 -validity 10000 -dname CN=me
apksigner sign --ks key.jks --ks-pass pass:android --out app.apk base.apk
cp app.apk /sdcard/Download/glassdesk.apk
echo "DONE: Download/glassdesk.apk"
