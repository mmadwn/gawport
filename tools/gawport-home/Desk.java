package com.mmadwn.gawport.home;

import android.content.Context;
import android.graphics.Color;
import android.text.format.DateFormat;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.ScrollView;
import android.widget.TextClock;
import android.widget.TextView;
import java.util.List;
import java.util.Locale;
import java.util.function.BiConsumer;

/**
 * Places everything by the light in the wallpaper: the time stands on it, the date is below it, the apps have
 * the rest. The dock is at the bottom, or at the side of a screen that is wide and low.
 */
final class Desk extends ViewGroup {
    interface EmptyPress { void at(int x, int y); }

    /** Where `Wallpaper.swift` draws the light, and how long it is. */
    private static final float LIGHT = 0.24f, LENGTH_UPRIGHT = 0.44f, LENGTH_WIDE = 0.28f;

    private final TextClock time, date;
    private final TextView note;
    private final ScrollView scroll;
    private final Grid grid;
    private final Dock dock;
    private int insetLeft, insetTop, insetRight, insetBottom, touchX, touchY;

    Desk(Context context) {
        super(context);
        // Android places a window below its bars unless it is told not to.
        setSystemUiVisibility(SYSTEM_UI_FLAG_LAYOUT_STABLE | SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        boolean isTablet = Look.isTablet(context);
        time = new TextClock(context);
        Look.widen(Look.onPicture(time, 0));
        time.setIncludeFontPadding(false);
        // As the status bar has it: some languages put a point between the numbers, and nobody needs AM or PM.
        time.setFormat12Hour(DateFormat.getBestDateTimePattern(Locale.getDefault(), "hm").replaceAll("[\\s\u00a0\u202f]*[abB]+[\\s\u00a0\u202f]*", ""));
        time.setFormat24Hour(DateFormat.getBestDateTimePattern(Locale.getDefault(), "Hm"));
        date = new TextClock(context);
        Look.onPicture(date, isTablet ? 18 : 16);
        String day = DateFormat.getBestDateTimePattern(Locale.getDefault(), "EEEEMMMMd");
        date.setFormat12Hour(day);
        date.setFormat24Hour(day);
        note = Look.onPicture(new TextView(context), isTablet ? 17 : 15);
        note.setAlpha(0.8f);
        note.setGravity(Gravity.CENTER);
        note.setVisibility(GONE);
        grid = new Grid(context);
        scroll = new ScrollView(context);
        scroll.setFillViewport(true);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setVerticalFadingEdgeEnabled(true);
        scroll.setFadingEdgeLength(Look.dp(context, 28));
        scroll.addView(grid);
        dock = new Dock(context);
        for (View part : new View[] {time, date, note, scroll, dock}) addView(part);
    }

    void show(List<AppList.App> own, List<AppList.App> inDock, BiConsumer<AppList.App, View> open, BiConsumer<AppList.App, View> hold) {
        boolean hasStore = !inDock.isEmpty() && inDock.get(0).name.getPackageName().equals("com.android.vending");
        note.setText(hasStore ? R.string.empty : R.string.empty_without_store);
        note.setVisibility(own.isEmpty() ? VISIBLE : GONE);
        Tile.fill(grid, own, true, open, hold);
        Tile.fill(dock, inDock, false, open, hold);
        dock.setVisibility(inDock.isEmpty() ? GONE : VISIBLE);
    }

    void scrollToTop() { scroll.smoothScrollTo(0, 0); }

    /** The part of the picture's light that is taken away. */
    void setShade(float part) { setBackgroundColor(Color.argb(Math.round(part * 255), 0, 0, 0)); }

    /** For a long press where nothing is. */
    void setOnEmptyPress(EmptyPress press) {
        OnLongClickListener listener = view -> {
            press.at(touchX, touchY);
            return true;
        };
        setOnLongClickListener(listener);
        grid.setOnLongClickListener(listener);
    }

    @Override public boolean dispatchTouchEvent(MotionEvent event) {
        if (event.getActionMasked() == MotionEvent.ACTION_DOWN) {
            touchX = Math.round(event.getX());
            touchY = Math.round(event.getY());
        }
        return super.dispatchTouchEvent(event);
    }

    @Override public WindowInsets onApplyWindowInsets(WindowInsets insets) {
        insetLeft = insets.getSystemWindowInsetLeft();
        insetTop = insets.getSystemWindowInsetTop();
        insetRight = insets.getSystemWindowInsetRight();
        insetBottom = insets.getSystemWindowInsetBottom();
        requestLayout();
        return insets;
    }

    private int dp(float value) { return Look.dp(getContext(), value); }

    @Override protected void onMeasure(int widthSpec, int heightSpec) {
        setMeasuredDimension(MeasureSpec.getSize(widthSpec), MeasureSpec.getSize(heightSpec));
    }

    @Override protected void onLayout(boolean isChanged, int l, int t, int r, int b) {
        int width = r - l, height = b - t, icon = Look.icon(getContext()), light = Math.round(height * LIGHT);
        boolean isLow = width > height && height < dp(480), isTablet = Look.isTablet(getContext());

        // The time is about as wide as the light, or as high as there is room for. A device that stands on
        // its port on the Mac does the same.
        float length = width * (width < height ? LENGTH_UPRIGHT : LENGTH_WIDE), room = light - insetTop;
        float size = Math.min(length * 0.36f, room * 0.62f);
        time.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, size);
        measure(time, width, height);
        place(time, (width - time.getMeasuredWidth()) / 2, Math.round(light - size * 0.36f) - time.getBaseline());
        measure(date, width, height);
        int below = light + dp(isLow ? 12 : 22);
        place(date, (width - date.getMeasuredWidth()) / 2, below);

        int margin = dp(isTablet ? 48 : 16), top = below + date.getMeasuredHeight() + dp(isLow ? 10 : 28), bottom = height - insetBottom - dp(isLow ? 0 : 12);
        int left = insetLeft + margin, right = width - insetRight - margin;
        int columns, pitch;
        if (isLow) {
            // The apps stay in the middle, under the time.
            dock.arrange(1, icon + dp(8), dp(10));
            measure(dock, width, height);
            int side = dock.getMeasuredWidth(), high = height - insetTop - insetBottom;
            place(dock, right - side, insetTop + (high - dock.getMeasuredHeight()) / 2);
            left += side + margin;
            right -= side + margin;
        }
        columns = Math.max(4, Math.min(8, (int) ((right - left) / (1.45f * icon))));
        pitch = Math.min((right - left) / columns, Math.round(1.9f * icon));
        if (!isLow) {
            // On a phone the dock's apps continue the columns above them.
            dock.arrange(4, isTablet ? Math.round(1.4f * icon) : pitch, dp(12));
            measure(dock, width, height);
            bottom -= dock.getMeasuredHeight();
            place(dock, (width - dock.getMeasuredWidth()) / 2, bottom);
            bottom -= dp(8);
        }
        grid.arrange(columns, pitch, dp(isLow ? 4 : 12));
        scroll.measure(MeasureSpec.makeMeasureSpec(columns * pitch, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(Math.max(bottom - top, 0), MeasureSpec.EXACTLY));
        place(scroll, (left + right - columns * pitch) / 2, top);
        if (note.getVisibility() != GONE) {
            measure(note, Math.min(right - left, dp(isTablet ? 640 : isLow ? 480 : 280)), height);
            place(note, (width - note.getMeasuredWidth()) / 2, bottom - note.getMeasuredHeight() - dp(isLow ? 40 : 24));
        }
    }

    private static void measure(View view, int width, int height) {
        view.measure(MeasureSpec.makeMeasureSpec(width, MeasureSpec.AT_MOST), MeasureSpec.makeMeasureSpec(height, MeasureSpec.AT_MOST));
    }

    private static void place(View view, int x, int y) { view.layout(x, y, x + view.getMeasuredWidth(), y + view.getMeasuredHeight()); }

    /** The apps in rows. A single row that is not full is in the middle. */
    private static final class Grid extends ViewGroup {
        private int columns = 4, pitch, gap;

        Grid(Context context) { super(context); }

        void arrange(int columns, int pitch, int gap) {
            if (this.columns == columns && this.pitch == pitch && this.gap == gap) return;
            this.columns = columns;
            this.pitch = pitch;
            this.gap = gap;
            requestLayout();
        }

        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int high = 0;
            for (int first = 0; first < getChildCount(); first += columns) {
                int row = 0;
                for (int i = first; i < Math.min(first + columns, getChildCount()); i++) {
                    getChildAt(i).measure(MeasureSpec.makeMeasureSpec(pitch, MeasureSpec.EXACTLY), MeasureSpec.UNSPECIFIED);
                    row = Math.max(row, getChildAt(i).getMeasuredHeight());
                }
                high += row + (first == 0 ? 0 : gap);
            }
            setMeasuredDimension(columns * pitch, resolveSize(high, heightSpec));
        }

        @Override protected void onLayout(boolean isChanged, int l, int t, int r, int b) {
            boolean isRtl = getLayoutDirection() == LAYOUT_DIRECTION_RTL;
            int count = getChildCount(), y = 0, start = count < columns ? (columns - count) * pitch / 2 : 0;
            for (int first = 0; first < count; first += columns) {
                int row = 0;
                for (int i = first; i < Math.min(first + columns, count); i++) {
                    View tile = getChildAt(i);
                    int x = start + (i - first) * pitch;
                    if (isRtl) x = r - l - x - pitch;
                    tile.layout(x, y, x + pitch, y + tile.getMeasuredHeight());
                    row = Math.max(row, tile.getMeasuredHeight());
                }
                y += row + gap;
            }
        }
    }

    /** The few apps that every device needs, on a tray. */
    private static final class Dock extends ViewGroup {
        private int columns = 4, pitch, padding;

        Dock(Context context) { super(context); }

        void arrange(int columns, int pitch, int padding) {
            if (this.columns != columns || this.pitch != pitch) requestLayout();
            this.columns = columns;
            this.pitch = pitch;
            this.padding = padding;
            // The tray's corners have the same middle as those of the icons in it.
            setBackground(new Look.Plate(Look.TRAY, Look.RING, Math.max(1, Look.dp(getContext(), 0.5f)), Look.icon(getContext()) * Look.CORNER + padding));
        }

        @Override protected void onMeasure(int widthSpec, int heightSpec) {
            int icon = Look.icon(getContext()), long_ = (getChildCount() - 1) * pitch + icon + 2 * padding, short_ = icon + 2 * padding;
            for (int i = 0; i < getChildCount(); i++) measureChild(getChildAt(i), MeasureSpec.UNSPECIFIED, MeasureSpec.UNSPECIFIED);
            setMeasuredDimension(columns == 1 ? short_ : long_, columns == 1 ? long_ : short_);
        }

        @Override protected void onLayout(boolean isChanged, int l, int t, int r, int b) {
            boolean isRtl = getLayoutDirection() == LAYOUT_DIRECTION_RTL;
            for (int i = 0; i < getChildCount(); i++) {
                View tile = getChildAt(isRtl && columns > 1 ? getChildCount() - 1 - i : i);
                int x = padding + (columns == 1 ? 0 : i * pitch), y = padding + (columns == 1 ? i * pitch : 0);
                tile.layout(x, y, x + tile.getMeasuredWidth(), y + tile.getMeasuredHeight());
            }
        }
    }
}
