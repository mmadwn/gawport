package com.mmadwn.gawport.home;

import android.app.Activity;
import android.app.ActivityOptions;
import android.app.WallpaperColors;
import android.app.WallpaperManager;
import android.content.Intent;
import android.content.pm.LauncherApps;
import android.graphics.Color;
import android.graphics.Rect;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.UserHandle;
import android.provider.Settings;
import android.view.View;
import android.window.OnBackInvokedDispatcher;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * The home screen that Gawport gives a new device: the time on the light of the wallpaper, the apps that
 * somebody chose, and a dock. It keeps nothing, so Gawport can replace it at any time.
 */
public final class Home extends Activity {
    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Runnable load = this::load;
    private final WallpaperManager.OnColorsChangedListener recolor = (colors, which) -> {
        if ((which & WallpaperManager.FLAG_SYSTEM) != 0) shade(colors);
    };
    private AppList apps;
    private Desk desk;
    private Menu menu;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        apps = new AppList(this);
        desk = new Desk(this);
        setContentView(desk);
        // Android asks for transparency and then puts a veil behind the buttons all the same.
        if (Build.VERSION.SDK_INT >= 29) getWindow().setNavigationBarContrastEnforced(false);
        // There is nothing behind a home screen.
        if (Build.VERSION.SDK_INT >= 33) getOnBackInvokedDispatcher().registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, () -> { });
        desk.setOnEmptyPress(this::openDeskMenu);
        getSystemService(LauncherApps.class).registerCallback(changes, main);
        WallpaperManager wallpaper = getSystemService(WallpaperManager.class);
        wallpaper.addOnColorsChangedListener(recolor, main);
        worker.execute(() -> {
            WallpaperColors colors = wallpaper.getWallpaperColors(WallpaperManager.FLAG_SYSTEM);
            main.post(() -> shade(colors));
        });
        load();
    }

    /** The middle of the picture, also when it is wider than the screen. Android begins at its edge. */
    @Override public void onAttachedToWindow() {
        super.onAttachedToWindow();
        getSystemService(WallpaperManager.class).setWallpaperOffsets(desk.getWindowToken(), 0.5f, 0.5f);
    }

    @Override protected void onDestroy() {
        getSystemService(LauncherApps.class).unregisterCallback(changes);
        getSystemService(WallpaperManager.class).removeOnColorsChangedListener(recolor);
        main.removeCallbacksAndMessages(null);
        worker.shutdown();
        super.onDestroy();
    }

    /** The home button, while the home screen is there already. */
    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        closeMenu();
        desk.scrollToTop();
    }

    @Override protected void onStop() {
        super.onStop();
        closeMenu();
    }

    @Override public void onBackPressed() { }

    // The apps

    private void load() {
        worker.execute(() -> {
            List<AppList.App> own = apps.own(), dock = apps.dock();
            main.post(() -> {
                if (!isDestroyed()) desk.show(own, dock, this::open, this::openAppMenu);
            });
        });
    }

    private final LauncherApps.Callback changes = new LauncherApps.Callback() {
        /** Several apps often change at once. */
        private void changed() {
            main.removeCallbacks(load);
            main.postDelayed(load, 100);
        }
        @Override public void onPackageAdded(String name, UserHandle user) { changed(); }
        @Override public void onPackageRemoved(String name, UserHandle user) { changed(); }
        @Override public void onPackageChanged(String name, UserHandle user) { changed(); }
        @Override public void onPackagesAvailable(String[] names, UserHandle user, boolean isReplacing) { changed(); }
        @Override public void onPackagesUnavailable(String[] names, UserHandle user, boolean isReplacing) { changed(); }
    };

    /** The app grows out of its icon. */
    private void open(AppList.App app, View icon) {
        Intent intent = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setComponent(app.name)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED);
        start(intent, ActivityOptions.makeClipRevealAnimation(icon, 0, 0, icon.getWidth(), icon.getHeight()).toBundle());
    }

    private boolean start(Intent intent, Bundle options) {
        try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), options);
            return true;
        } catch (RuntimeException gone) {
            // Uninstalled a moment ago, or not to be had on this Android.
            load();
            return false;
        }
    }

    // Menus

    private void openAppMenu(AppList.App app, View icon) {
        Uri uri = Uri.fromParts("package", app.name.getPackageName(), null);
        Rect place = new Rect(0, 0, icon.getWidth(), icon.getHeight());
        desk.offsetDescendantRectToMyCoords(icon, place);
        Menu menu = new Menu(this).add(R.string.app_info, () -> start(new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, uri), null));
        if (!app.isSystem) menu.add(R.string.uninstall, () -> start(new Intent(Intent.ACTION_DELETE, uri), null));
        open(menu, place);
    }

    private void openDeskMenu(int x, int y) {
        open(new Menu(this).add(R.string.wallpaper, this::chooseWallpaper)
                .add(R.string.settings, () -> start(new Intent(Settings.ACTION_SETTINGS), null)), new Rect(x, y, x, y));
    }

    /** The page in Android's settings. Its name is not public, so there is a way without it. */
    private void chooseWallpaper() {
        if (!start(new Intent("android.settings.WALLPAPER_SETTINGS"), null)) start(Intent.createChooser(new Intent(Intent.ACTION_SET_WALLPAPER), null), null);
    }

    private void open(Menu next, Rect place) {
        closeMenu();
        menu = next;
        menu.open(desk, place);
    }

    private void closeMenu() {
        if (menu != null) menu.dismiss();
        menu = null;
    }

    // The wallpaper

    /**
     * Darkens a bright picture until white text on it has a contrast of 4.5 to 1. Ours is dark enough as it is.
     */
    private void shade(WallpaperColors colors) {
        float light = 0;
        if (colors != null) {
            for (Color color : new Color[] {colors.getPrimaryColor(), colors.getSecondaryColor()}) if (color != null) light = Math.max(light, color.luminance());
        }
        // In places a picture is brighter than its main colours.
        light = Math.min(light * 1.4f, 1);
        float most = 1.05f / 4.5f - 0.05f;
        desk.setShade(light > most ? 1 - (float) Math.pow(most / light, 1 / 2.2) : 0);
    }
}
