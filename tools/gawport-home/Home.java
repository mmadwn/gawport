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
import android.os.Parcel;
import android.os.UserHandle;
import android.provider.Settings;
import android.view.Display;
import android.view.View;
import android.window.OnBackInvokedDispatcher;
import java.util.Arrays;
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
        // Once is enough, and this runs after the first layout.
        desk.post(() -> {
            if (desk.isAttachedToWindow()) wallpaper.setWallpaperOffsets(desk.getWindowToken(), middle(), 0.5f);
        });
        worker.execute(() -> {
            WallpaperColors colors = wallpaper.getWallpaperColors(WallpaperManager.FLAG_SYSTEM);
            main.post(() -> shade(colors));
        });
        load();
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
     * Where the light of our picture is below the time on a wide screen that is held upright. Android begins at
     * the left edge of a picture, and since version 15 it only keeps as much of it as two screens are wide. With
     * the middle further away than that, the edge is right: there the light is out of sight.
     */
    private float middle() {
        Display.Mode panel = getWindowManager().getDefaultDisplay().getMode();
        float shape = (float) panel.getPhysicalWidth() / panel.getPhysicalHeight(), screens = shape * shape;
        if (Build.VERSION.SDK_INT < 35 || screens <= 2) return 0.5f;
        return screens <= 3 ? (screens - 1) / 2 : 0;
    }

    /**
     * Darkens a picture until white text has a contrast of 4.5 to 1 on nearly all of it. Ours is dark enough.
     */
    private void shade(WallpaperColors colors) {
        float light = colors == null ? 0 : brightest(colors), most = 1.05f / 4.5f - 0.05f;
        desk.setShade(light > most ? 1 - (float) Math.pow(most / light, 1 / 2.2) : 0);
    }

    /**
     * How bright the picture gets, without the brightest three of a hundred parts. The colors that Android calls
     * the main ones are the most colorful, and may miss a white sky. How much there is of each color is only in
     * the parcel, since Android 12; without that, the main ones have to do.
     */
    private static float brightest(WallpaperColors colors) {
        Parcel parcel = Parcel.obtain();
        try {
            colors.writeToParcel(parcel, 0);
            parcel.setDataPosition(0);
            for (int main = parcel.readInt(); main > 0; main--) parcel.readInt();
            int count = parcel.readInt();
            if (count > 0 && parcel.dataAvail() == count * 8 + 4) {
                float[][] parts = new float[count][];
                float all = 0, seen = 0;
                for (int i = 0; i < count; i++) {
                    parts[i] = new float[] {Color.luminance(parcel.readInt()), parcel.readInt()};
                    all += parts[i][1];
                }
                Arrays.sort(parts, (a, b) -> Float.compare(b[0], a[0]));
                for (float[] part : parts) if ((seen += part[1]) > all * 0.03f) return part[0];
            }
        } finally {
            parcel.recycle();
        }
        float light = 0;
        for (Color color : new Color[] {colors.getPrimaryColor(), colors.getSecondaryColor(), colors.getTertiaryColor()}) {
            if (color != null) light = Math.max(light, color.luminance());
        }
        return light;
    }
}
