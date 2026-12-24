import android.app.WallpaperManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.ContextWrapper;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.Drawable;
import android.os.Looper;
import android.os.ParcelFileDescriptor;
import android.util.DisplayMetrics;
import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.FileDescriptor;
import java.io.FileOutputStream;
import java.io.IOException;
import java.lang.reflect.Field;
import java.nio.charset.StandardCharsets;
import java.util.HashSet;
import java.util.Set;

/**
 * Tells and does what no adb command can. `GuestHelper` in GawportCore copies it into the guest,
 * runs it as the user of `adb shell`, and removes it. The jobs:
 *
 *   wallpaper        print the id of the wallpaper; 0 means that nobody has chosen one
 *   set-wallpaper    make the PNG on standard input the wallpaper, if the id is still 0
 *   use-wallpaper    the same, whatever is there now
 *   apps             print the apps of the launcher and those that are switched off; `GuestApps` reads the format
 *
 * It uses calls that Android hides from apps. When one is gone, it says so and exits with 1.
 */
public final class Helper {
    private static final int ICON_SIDE = 192;

    public static void main(String[] args) {
        int status = 0;
        try {
            Looper.prepareMainLooper();
            Context context = shellContext();
            switch (args[0]) {
                case "wallpaper": System.out.println(wallpaperId(wallpapers(context))); break;
                case "set-wallpaper": if (wallpaperId(wallpapers(context)) == 0) setWallpaper(wallpapers(context)); break;
                case "use-wallpaper": setWallpaper(wallpapers(context)); break;
                case "apps": listApps(context.getPackageManager()); break;
                default: throw new IllegalArgumentException("unknown job " + args[0]);
            }
        } catch (Throwable error) {
            // Left to Android, this would count as the crash of an app.
            while (error.getCause() != null) error = error.getCause();
            System.err.println(error);
            status = 1;
        }
        System.exit(status);
    }

    /** The system's context under the name of the shell's package: Android checks that name against the user. */
    private static Context shellContext() throws Exception {
        Class<?> thread = Class.forName("android.app.ActivityThread");
        Object main = thread.getMethod("systemMain").invoke(null);
        return new ContextWrapper((Context) thread.getMethod("getSystemContext").invoke(main)) {
            @Override public String getPackageName() { return "com.android.shell"; }
            @Override public String getOpPackageName() { return "com.android.shell"; }
            @Override public Context getApplicationContext() { return this; }
        };
    }

    // The wallpaper

    private static WallpaperManager wallpapers(Context context) throws Exception {
        WallpaperManager manager = (WallpaperManager) context.getSystemService(Context.WALLPAPER_SERVICE);
        // It was made with the system's own context.
        Field field = WallpaperManager.class.getDeclaredField("mContext");
        field.setAccessible(true);
        field.set(manager, context);
        return manager;
    }

    /**
     * Above 0 when someone has chosen a picture for the home or the lock screen, or a live wallpaper. From its
     * second start on, Android has a number for its own picture too, but no file.
     */
    private static int wallpaperId(WallpaperManager manager) throws IOException {
        boolean isChosen = manager.getWallpaperInfo() != null;
        for (int which : new int[] {WallpaperManager.FLAG_SYSTEM, WallpaperManager.FLAG_LOCK}) {
            try (ParcelFileDescriptor picture = manager.getWallpaperFile(which)) { isChosen |= picture != null; }
        }
        if (!isChosen) return 0;
        return Math.max(1, Math.max(manager.getWallpaperId(WallpaperManager.FLAG_SYSTEM), manager.getWallpaperId(WallpaperManager.FLAG_LOCK)));
    }

    private static void setWallpaper(WallpaperManager manager) throws IOException {
        manager.setStream(System.in, null, true, WallpaperManager.FLAG_SYSTEM | WallpaperManager.FLAG_LOCK);
        if (wallpaperId(manager) == 0) throw new IOException("Android did not take the picture");
    }

    // The apps

    /**
     * "gawport-apps", then for each app its package, name, version, "system" or "user" and behind it
     * " game" or " other" and maybe " off", and icon, then an empty field. A field is its length (4 bytes, big endian) and its bytes.
     */
    private static void listApps(PackageManager packages) throws Exception {
        Intent launcher = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER);
        DataOutputStream out = new DataOutputStream(new BufferedOutputStream(new FileOutputStream(FileDescriptor.out), 65536));
        out.writeBytes("gawport-apps");
        Set<String> seen = new HashSet<>();
        // Also before a phone with a PIN is unlocked, when Android hides most of them.
        int all = PackageManager.MATCH_DIRECT_BOOT_AWARE | PackageManager.MATCH_DIRECT_BOOT_UNAWARE | PackageManager.MATCH_DISABLED_COMPONENTS;
        for (ResolveInfo entry : packages.queryIntentActivities(launcher, all)) {
            ApplicationInfo app = entry.activityInfo.applicationInfo;
            // Apps switch single ways to open them off, and those nobody wants to see.
            if (!isOn(entry, packages)) continue;
            // Gawport opens an app by its package, so the first of its activities stands for it.
            if (!seen.add(app.packageName)) continue;
            try {
                out.write(describe(entry, app, packages));
            } catch (Exception | OutOfMemoryError gone) {
                // Uninstalled while the list is read, for example. The others still have names.
            }
        }
        out.writeInt(0);
        out.close();
    }

    private static boolean isOn(ResolveInfo entry, PackageManager packages) {
        int chosen = packages.getComponentEnabledSetting(new ComponentName(entry.activityInfo.packageName, entry.activityInfo.name));
        return chosen == PackageManager.COMPONENT_ENABLED_STATE_DEFAULT ? entry.activityInfo.enabled : chosen == PackageManager.COMPONENT_ENABLED_STATE_ENABLED;
    }

    /** All or nothing: half an app would spoil those behind it. */
    private static byte[] describe(ResolveInfo entry, ApplicationInfo app, PackageManager packages) throws Exception {
        PackageInfo info = packages.getPackageInfo(app.packageName, 0);
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        DataOutputStream out = new DataOutputStream(bytes);
        put(out, app.packageName);
        put(out, entry.loadLabel(packages).toString());
        // With the time, because a test build often comes again under the same number.
        put(out, info.getLongVersionCode() + "-" + info.lastUpdateTime / 1000);
        put(out, ((app.flags & ApplicationInfo.FLAG_SYSTEM) != 0 ? "system" : "user")
                + (app.category == ApplicationInfo.CATEGORY_GAME ? " game" : " other") + (app.enabled ? "" : " off"));
        put(out, icon(entry, packages));
        return bytes.toByteArray();
    }

    private static void put(DataOutputStream out, String text) throws IOException {
        put(out, text.getBytes(StandardCharsets.UTF_8));
    }

    private static void put(DataOutputStream out, byte[] field) throws IOException {
        out.writeInt(field.length);
        out.write(field);
    }

    /**
     * The icon as a PNG that fills its square, so that every window can cut it to a shape of its own.
     * Empty when the app's own is broken.
     */
    private static byte[] icon(ResolveInfo entry, PackageManager packages) {
        try {
            Drawable icon = null;
            try {
                // The sharpest one, whatever the density of the screen.
                icon = packages.getResourcesForApplication(entry.activityInfo.applicationInfo)
                        .getDrawableForDensity(entry.getIconResource(), DisplayMetrics.DENSITY_XXXHIGH, null);
            } catch (Exception missing) { }
            if (icon == null) icon = entry.loadIcon(packages);
            Bitmap bitmap = Bitmap.createBitmap(ICON_SIDE, ICON_SIDE, Bitmap.Config.ARGB_8888);
            Canvas canvas = new Canvas(bitmap);
            if (icon instanceof AdaptiveIconDrawable) {
                // Android shows the middle two thirds of both layers.
                AdaptiveIconDrawable layers = (AdaptiveIconDrawable) icon;
                canvas.drawColor(Color.WHITE);
                draw(layers.getBackground(), canvas, -ICON_SIDE / 4);
                draw(layers.getForeground(), canvas, -ICON_SIDE / 4);
            } else {
                draw(icon, canvas, 0);
                if (Color.alpha(bitmap.getPixel(2, 2)) < 255 || Color.alpha(bitmap.getPixel(ICON_SIDE - 3, ICON_SIDE - 3)) < 255) {
                    // An old one with a shape of its own goes on white, as launchers do it.
                    canvas.drawColor(Color.WHITE);
                    draw(icon, canvas, ICON_SIDE * 15 / 100);
                }
            }
            ByteArrayOutputStream png = new ByteArrayOutputStream();
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, png);
            bitmap.recycle();
            return png.toByteArray();
        } catch (Exception | OutOfMemoryError broken) {
            return new byte[0];
        }
    }

    private static void draw(Drawable drawable, Canvas canvas, int inset) {
        if (drawable == null) return;
        drawable.setBounds(inset, inset, ICON_SIDE - inset, ICON_SIDE - inset);
        drawable.draw(canvas);
    }
}
