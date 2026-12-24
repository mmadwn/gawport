package com.mmadwn.gawport.home;

import android.content.Context;
import android.graphics.Rect;
import android.graphics.drawable.StateListDrawable;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup.LayoutParams;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.PopupWindow;
import android.widget.TextView;

/** What can be done with the thing under a long press. */
final class Menu {
    private final Context context;
    private final LinearLayout list;
    private final PopupWindow window;

    Menu(Context context) {
        this.context = context;
        list = new LinearLayout(context);
        list.setOrientation(LinearLayout.VERTICAL);
        int edge = dp(6);
        list.setPadding(edge, edge, edge, edge);
        list.setMinimumWidth(dp(184));
        list.setBackground(new Look.Plate(Look.PLATE, 0x29FFFFFF, Math.max(1, dp(0.5f)), dp(18)));
        list.setElevation(dp(12));
        // The shadow needs room inside the window.
        FrameLayout around = new FrameLayout(context);
        around.setClipToPadding(false);
        around.setPadding(dp(24), dp(24), dp(24), dp(24));
        around.addView(list);
        window = new PopupWindow(around, LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, true);
        window.setClippingEnabled(false);
        around.setOnClickListener(view -> window.dismiss());
    }

    private int dp(float value) { return Look.dp(context, value); }

    Menu add(int label, Runnable action) {
        TextView row = new TextView(context) {
            @Override public CharSequence getAccessibilityClassName() { return Button.class.getName(); }
        };
        row.setText(label);
        row.setTextColor(0xFFFFFFFF);
        row.setTextSize(15);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinHeight(dp(48));
        row.setPadding(dp(14), 0, dp(14), 0);
        StateListDrawable back = new StateListDrawable();
        Look.Plate lit = new Look.Plate(Look.PRESSED, 0, 0, dp(12));
        back.addState(new int[] {android.R.attr.state_pressed}, lit);
        back.addState(new int[] {android.R.attr.state_focused}, new Look.Plate(0, Look.LIVE, dp(2), dp(12)));
        row.setBackground(back);
        row.setFocusable(true);
        row.setDefaultFocusHighlightEnabled(false);
        row.setOnClickListener(view -> {
            window.dismiss();
            action.run();
        });
        list.addView(row, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        return this;
    }

    /** Above that place, or below it where there is no room. It grows out of it. */
    void open(View desk, Rect about) {
        View around = window.getContentView();
        around.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED);
        int width = around.getMeasuredWidth(), height = around.getMeasuredHeight(), gap = dp(16);
        int x = Math.max(dp(-12), Math.min(about.centerX() - width / 2, desk.getWidth() - width + dp(12)));
        boolean isAbove = about.top + gap - height > dp(12);
        int y = isAbove ? about.top + gap - height : about.bottom - gap;
        window.showAtLocation(desk, Gravity.TOP | Gravity.LEFT, x, y);
        list.setPivotX(about.centerX() - x - dp(24));
        list.setPivotY(isAbove ? height - dp(48) : 0);
        list.setScaleX(0.94f);
        list.setScaleY(0.94f);
        list.setAlpha(0);
        list.animate().scaleX(1).scaleY(1).alpha(1).setDuration(160).setInterpolator(Tile.QUICK);
    }

    void dismiss() { window.dismiss(); }
}
