package com.mmadwn.gawport.home;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Outline;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PixelFormat;
import android.graphics.Rect;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.widget.TextView;
import java.io.File;

/** The brand on this screen. The values are those of `Brand.swift` in dark mode, and of the grid on the Mac. */
final class Look {
    static final int LIVE = 0xFF32D8CD, PLATE = 0xFF22262B, RING = 0x1AFFFFFF, TRAY = 0x14FFFFFF, PRESSED = 0x1FFFFFFF;
    /** Corners of an icon, as a part of its side. */
    static final float CORNER = 14f / 60;

    private Look() { }

    static int dp(Context context, float value) { return Math.round(value * context.getResources().getDisplayMetrics().density); }

    static boolean isTablet(Context context) { return context.getResources().getConfiguration().smallestScreenWidthDp >= 600; }

    static int icon(Context context) { return dp(context, isTablet(context) ? 72 : 60); }

    /** White with a soft shadow, for pictures that are not as dark as ours. */
    static TextView onPicture(TextView text, float size) {
        float density = text.getResources().getDisplayMetrics().density;
        text.setTextColor(0xFFFFFFFF);
        text.setTextSize(size);
        text.setShadowLayer(3 * density, 0, density / 2, 0x80000000);
        return text;
    }

    /** The wide face of the brand, as far as Android has one: some versions have no font that can be wide. */
    static void widen(TextView text) {
        File font = new File("/system/fonts/RobotoFlex-Regular.ttf");
        text.setTypeface(font.canRead() ? Typeface.createFromFile(font) : Typeface.create("sans-serif-medium", Typeface.NORMAL));
        text.setFontVariationSettings("'wdth' 140, 'wght' 560, 'opsz' 60");
    }

    /**
     * A rectangle whose corners begin gently, as on the Mac, and not with a quarter of a circle. The numbers
     * are parts of the radius: how far a point is from the corner along the edge that leads to it, and along
     * the next one.
     */
    static Path rounded(RectF area, float radius) {
        float r = Math.min(radius, Math.min(area.width(), area.height()) / 2 / REACH);
        Path path = new Path();
        // The corners clockwise from the top right, each with the way back along its first edge and on along its second.
        float[][] corners = {{area.right, area.top, -r, 0, 0, r}, {area.right, area.bottom, 0, -r, -r, 0},
                             {area.left, area.bottom, r, 0, 0, -r}, {area.left, area.top, 0, r, r, 0}};
        path.moveTo(area.left + REACH * r, area.top);
        for (float[] corner : corners) {
            path.lineTo(corner[0] + REACH * corner[2], corner[1] + REACH * corner[3]);
            bend(path, corner, 1.088493f, 0, 0.868407f, 0, 0.631494f, 0.074911f);
            bend(path, corner, 0.372824f, 0.169060f, 0.169060f, 0.372824f, 0.074911f, 0.631494f);
            bend(path, corner, 0, 0.868407f, 0, 1.088493f, 0, REACH);
        }
        path.close();
        return path;
    }

    private static final float REACH = 1.528665f;

    private static void bend(Path path, float[] c, float a1, float b1, float a2, float b2, float a3, float b3) {
        path.cubicTo(c[0] + a1 * c[2] + b1 * c[4], c[1] + a1 * c[3] + b1 * c[5], c[0] + a2 * c[2] + b2 * c[4], c[1] + a2 * c[3] + b2 * c[5],
                     c[0] + a3 * c[2] + b3 * c[4], c[1] + a3 * c[3] + b3 * c[5]);
    }

    /** A surface or a line in that shape. */
    static final class Plate extends Drawable {
        private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG), line = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float radius;
        private Path path = new Path(), edge = new Path();

        Plate(int color, int lineColor, float lineWidth, float radius) {
            fill.setColor(color);
            line.setColor(lineColor);
            line.setStyle(Paint.Style.STROKE);
            line.setStrokeWidth(lineWidth);
            this.radius = radius;
        }

        @Override protected void onBoundsChange(Rect bounds) {
            RectF area = new RectF(bounds);
            path = rounded(area, radius);
            float half = line.getStrokeWidth() / 2;
            area.inset(half, half);
            edge = rounded(area, radius - half);
        }

        @Override public void draw(Canvas canvas) {
            canvas.drawPath(path, fill);
            canvas.drawPath(edge, line);
        }

        @Override public void getOutline(Outline outline) { outline.setRoundRect(getBounds(), radius); }
        @Override public void setAlpha(int alpha) { }
        @Override public void setColorFilter(ColorFilter filter) { }
        @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
    }
}
