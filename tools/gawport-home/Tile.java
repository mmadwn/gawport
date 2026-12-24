package com.mmadwn.gawport.home;

import android.content.Context;
import android.graphics.drawable.StateListDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.animation.PathInterpolator;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.function.BiConsumer;

/** An app: its icon, and in the grid its name below it. */
final class Tile extends LinearLayout {
    /** Fast at first, so that a press answers at once. */
    static final PathInterpolator QUICK = new PathInterpolator(0.23f, 1, 0.32f, 1);

    private final AppList.App app;
    private final ImageView icon;

    private Tile(Context context, AppList.App app, boolean isNamed, BiConsumer<AppList.App, View> open, BiConsumer<AppList.App, View> hold) {
        super(context);
        this.app = app;
        setOrientation(VERTICAL);
        setGravity(Gravity.CENTER_HORIZONTAL);
        int side = Look.icon(context), padding = isNamed ? Look.dp(context, 4) : 0;
        setPadding(Look.dp(context, isNamed ? 1 : 0), padding, Look.dp(context, isNamed ? 1 : 0), padding);
        icon = new ImageView(context);
        icon.setImageBitmap(app.icon);
        addView(icon, new LayoutParams(side, side));
        if (isNamed) {
            TextView name = Look.onPicture(new TextView(context), Look.isTablet(context) ? 14 : 12);
            name.setText(app.label);
            name.setGravity(Gravity.CENTER_HORIZONTAL);
            name.setMaxLines(2);
            name.setEllipsize(TextUtils.TruncateAt.END);
            LayoutParams place = new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT);
            place.topMargin = Look.dp(context, 6);
            addView(name, place);
        }
        setContentDescription(app.label);
        setFocusable(true);
        setDefaultFocusHighlightEnabled(false);
        StateListDrawable ring = new StateListDrawable();
        ring.addState(new int[] {android.R.attr.state_focused}, new Look.Plate(0, Look.LIVE, Look.dp(context, 3), Look.dp(context, isNamed ? 12 : 14)));
        setForeground(ring);
        setOnClickListener(view -> open.accept(app, icon));
        setOnLongClickListener(view -> {
            hold.accept(app, icon);
            return true;
        });
    }

    @Override public CharSequence getAccessibilityClassName() { return Button.class.getName(); }

    @Override public void setPressed(boolean isPressed) {
        if (isPressed != isPressed()) {
            float size = isPressed ? 0.9f : 1;
            icon.animate().scaleX(size).scaleY(size).alpha(isPressed ? 0.8f : 1).setDuration(isPressed ? 90 : 220).setInterpolator(QUICK);
        }
        super.setPressed(isPressed);
    }

    /** Shows these apps. Those that were there keep their tiles, and new ones come in. */
    static void fill(ViewGroup group, List<AppList.App> apps, boolean isNamed, BiConsumer<AppList.App, View> open, BiConsumer<AppList.App, View> hold) {
        Map<AppList.App, View> old = new HashMap<>();
        boolean isFirst = group.getChildCount() == 0;
        for (int i = 0; i < group.getChildCount(); i++) old.put(((Tile) group.getChildAt(i)).app, group.getChildAt(i));
        if (group.getChildCount() == apps.size() && old.keySet().containsAll(apps)) return;
        View focused = group.getFocusedChild();
        group.removeAllViews();
        for (AppList.App app : apps) {
            View tile = old.get(app);
            if (tile == null) {
                tile = new Tile(group.getContext(), app, isNamed, open, hold);
                tile.setAlpha(0);
                if (!isFirst) {
                    tile.setScaleX(0.9f);
                    tile.setScaleY(0.9f);
                }
                tile.animate().alpha(1).scaleX(1).scaleY(1).setDuration(200).setInterpolator(QUICK);
            }
            group.addView(tile);
        }
        if (focused != null && focused.getParent() == group) focused.requestFocus();
    }
}
