package com.mmadwn.gawport.home;

import android.app.ActivityManager;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ApplicationInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.drawable.AdaptiveIconDrawable;
import android.graphics.drawable.Drawable;
import java.text.Collator;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;

/** What the home screen shows. Reads the names and icons of apps, on any thread but the main one. */
final class AppList {
    /** One app, with its icon cut to our shape. */
    static final class App {
        final ComponentName name;
        final String label;
        final boolean isSystem;
        final Bitmap icon;
        App(ComponentName name, String label, boolean isSystem, Bitmap icon) {
            this.name = name;
            this.label = label;
            this.isSystem = isSystem;
            this.icon = icon;
        }
    }

    /**
     * The store, the browser, the files and the settings: the first of each that is there. `AppGrid.needed` on
     * the Mac has the same.
     */
    private static final String[][] DOCK = {
        {"com.android.vending"}, {"com.android.chrome"},
        {"com.google.android.documentsui", "com.android.documentsui", "com.google.android.apps.nbu.files"}, {"com.android.settings"},
    };

    /** Off on a new device. `GuestHome.unneeded` on the Mac has the same, so one that is on was switched on by somebody. */
    private static final List<String> UNNEEDED = Arrays.asList(
        "com.google.android.gm", "com.google.android.youtube", "com.google.android.apps.youtube.music", "com.google.android.apps.maps",
        "com.google.android.googlequicksearchbox", "com.google.android.calendar",
        "com.google.android.apps.messaging", "com.google.android.apps.safetyhub", "com.android.stk");

    private final PackageManager packages;
    private final int side, density;
    private final Paint ring = new Paint(Paint.ANTI_ALIAS_FLAG);
    /** An install changes the path of an app, so an icon is drawn once for each version. */
    private final Map<String, App> known = new HashMap<>();

    AppList(Context context) {
        packages = context.getPackageManager();
        side = Look.icon(context);
        density = context.getSystemService(ActivityManager.class).getLauncherLargeIconDensity();
        ring.setStyle(Paint.Style.STROKE);
        ring.setStrokeWidth(context.getResources().getDisplayMetrics().density / 2);
        ring.setColor(Look.RING);
    }

    List<App> dock() {
        List<App> found = new ArrayList<>();
        for (String[] names : DOCK) {
            for (String name : names) {
                List<ResolveInfo> entries = query(name);
                if (!entries.isEmpty() && add(entries.get(0), found)) break;
            }
        }
        return found;
    }

    /**
     * Those that somebody installed, and those of Android's own that somebody switched on. The others are on
     * the Mac, under "Came with Android".
     */
    List<App> own() {
        List<App> found = new ArrayList<>();
        for (ResolveInfo entry : query(null)) {
            ApplicationInfo app = entry.activityInfo.applicationInfo;
            if (isSystem(app) && (isInDock(app.packageName) || !isSwitchedOn(app.packageName))) continue;
            add(entry, found);
        }
        Collator collator = Collator.getInstance();
        found.sort((a, b) -> collator.compare(a.label, b.label));
        return found;
    }

    /** False for one that is uninstalled while the list is read, for example. */
    private boolean add(ResolveInfo entry, List<App> found) {
        try {
            return found.add(describe(entry));
        } catch (RuntimeException | OutOfMemoryError gone) {
            return false;
        }
    }

    private static boolean isSystem(ApplicationInfo app) { return (app.flags & ApplicationInfo.FLAG_SYSTEM) != 0; }

    private static boolean isInDock(String name) {
        for (String[] names : DOCK) for (String known : names) if (known.equals(name)) return true;
        return false;
    }

    /** Android's settings leave no trace of that, but an app that is off is not in the list at all. */
    private boolean isSwitchedOn(String name) {
        if (UNNEEDED.contains(name)) return true;
        try {
            return packages.getApplicationEnabledSetting(name) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED;
        } catch (IllegalArgumentException gone) {
            return false;
        }
    }

    private List<ResolveInfo> query(String name) {
        Intent launcher = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER).setPackage(name);
        // Also in the first seconds of a start, when Android hides most of them.
        return packages.queryIntentActivities(launcher, PackageManager.MATCH_DIRECT_BOOT_AWARE | PackageManager.MATCH_DIRECT_BOOT_UNAWARE);
    }

    private App describe(ResolveInfo entry) {
        ApplicationInfo app = entry.activityInfo.applicationInfo;
        ComponentName name = new ComponentName(app.packageName, entry.activityInfo.name);
        return known.computeIfAbsent(name.flattenToString() + app.sourceDir, key -> new App(name, entry.loadLabel(packages).toString().trim(), isSystem(app), icon(entry)));
    }

    // Icons

    private Bitmap icon(ResolveInfo entry) {
        Drawable icon = null;
        try {
            icon = packages.getResourcesForApplication(entry.activityInfo.applicationInfo).getDrawableForDensity(entry.getIconResource(), density, null);
        } catch (Exception missing) { }
        if (icon == null) icon = entry.loadIcon(packages);
        Bitmap square = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(square);
        if (icon instanceof AdaptiveIconDrawable) {
            // Android shows the middle two thirds of both layers.
            AdaptiveIconDrawable layers = (AdaptiveIconDrawable) icon;
            canvas.drawColor(Color.WHITE);
            draw(layers.getBackground(), canvas, -side / 4);
            draw(layers.getForeground(), canvas, -side / 4);
        } else {
            draw(icon, canvas, 0);
            if (Color.alpha(square.getPixel(2, 2)) < 255 || Color.alpha(square.getPixel(side - 3, side - 3)) < 255) {
                // An old one with a shape of its own goes on white.
                canvas.drawColor(Color.WHITE);
                draw(icon, canvas, side * 15 / 100);
            }
        }
        Bitmap cut = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888);
        Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
        fill.setShader(new BitmapShader(square, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP));
        Canvas out = new Canvas(cut);
        out.drawPath(Look.rounded(new RectF(0, 0, side, side), side * Look.CORNER), fill);
        float half = ring.getStrokeWidth() / 2;
        out.drawPath(Look.rounded(new RectF(half, half, side - half, side - half), side * Look.CORNER - half), ring);
        square.recycle();
        return cut;
    }

    private void draw(Drawable drawable, Canvas canvas, int inset) {
        if (drawable == null) return;
        drawable.setBounds(inset, inset, side - inset, side - inset);
        drawable.draw(canvas);
    }
}
