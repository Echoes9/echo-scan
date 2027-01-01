package com.echoes9.echoscan;

import android.app.Activity;
import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import androidx.appcompat.app.AlertDialog;
import androidx.core.graphics.Insets;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsCompat;

import com.google.android.material.card.MaterialCardView;

/** 统一的磨砂玻璃风格 UI 构件（纯代码构建，避免大量 XML 布局）。 */
final class Ui {
    private Ui() {}

    static final int TEXT = 0xFF1B2233;
    static final int TEXT_SECONDARY = 0xFF5D677A;
    static final int ACCENT = 0xFF2F6BFF;
    static final int GREEN = 0xFF1F9D55;
    static final int ORANGE = 0xFFD97706;
    static final int RED = 0xFFD14343;

    static int dp(Context ctx, float value) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value,
                ctx.getResources().getDisplayMetrics()));
    }

    static void setupWindow(Activity activity) {
        WindowCompat.setDecorFitsSystemWindows(activity.getWindow(), false);
        WindowCompat.getInsetsController(activity.getWindow(), activity.getWindow().getDecorView())
                .setAppearanceLightStatusBars(true);
        WindowCompat.getInsetsController(activity.getWindow(), activity.getWindow().getDecorView())
                .setAppearanceLightNavigationBars(true);
    }

    static void applyInsets(View root) {
        ViewCompat.setOnApplyWindowInsetsListener(root, (v, insets) -> {
            Insets bars = insets.getInsets(WindowInsetsCompat.Type.systemBars());
            v.setPadding(0, bars.top, 0, bars.bottom);
            return insets;
        });
        ViewCompat.requestApplyInsets(root);
    }

    static GradientDrawable rounded(Context ctx, int color, float radiusDp, int strokeColor, float strokeDp) {
        GradientDrawable g = new GradientDrawable();
        g.setShape(GradientDrawable.RECTANGLE);
        g.setColor(color);
        g.setCornerRadius(dp(ctx, radiusDp));
        if (strokeColor != 0) g.setStroke(Math.max(1, dp(ctx, strokeDp)), strokeColor);
        return g;
    }

    static GradientDrawable gradientRounded(Context ctx, int[] colors, float radiusDp) {
        GradientDrawable g = new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, colors);
        g.setShape(GradientDrawable.RECTANGLE);
        g.setCornerRadius(dp(ctx, radiusDp));
        return g;
    }

    static TextView text(Context ctx, String value, float sp, int color, boolean bold) {
        TextView tv = new TextView(ctx);
        tv.setText(value);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        tv.setTextColor(color);
        if (bold) tv.setTypeface(Typeface.DEFAULT, Typeface.BOLD);
        tv.setIncludeFontPadding(false);
        return tv;
    }

    static MaterialCardView glassCard(Context ctx) {
        MaterialCardView card = new MaterialCardView(ctx);
        card.setCardBackgroundColor(Color.argb(184, 255, 255, 255));
        card.setRadius(dp(ctx, 20));
        card.setStrokeColor(Color.argb(150, 255, 255, 255));
        card.setStrokeWidth(Math.max(1, dp(ctx, 1)));
        card.setCardElevation(0f);
        card.setPreventCornerOverlap(false);
        card.setContentPadding(dp(ctx, 16), dp(ctx, 14), dp(ctx, 16), dp(ctx, 14));
        card.setLayoutParams(new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        return card;
    }

    static LinearLayout vertical(Context ctx) {
        LinearLayout ll = new LinearLayout(ctx);
        ll.setOrientation(LinearLayout.VERTICAL);
        return ll;
    }

    static LinearLayout horizontal(Context ctx) {
        LinearLayout ll = new LinearLayout(ctx);
        ll.setOrientation(LinearLayout.HORIZONTAL);
        ll.setGravity(Gravity.CENTER_VERTICAL);
        return ll;
    }

    static TextView sectionTitle(Context ctx, String title) {
        return text(ctx, title, 14f, TEXT, true);
    }

    static TextView label(Context ctx, String title) {
        TextView tv = text(ctx, title, 13f, TEXT_SECONDARY, false);
        tv.setLayoutParams(new LinearLayout.LayoutParams(dp(ctx, 58), ViewGroup.LayoutParams.WRAP_CONTENT));
        return tv;
    }

    static View spacer(Context ctx, int heightDp) {
        View v = new View(ctx);
        v.setLayoutParams(new LinearLayout.LayoutParams(1, dp(ctx, heightDp)));
        return v;
    }

    static LinearLayout.LayoutParams lpMatchWrap() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    static LinearLayout.LayoutParams lpWeight() {
        return new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
    }

    static TextView pillButton(Context ctx, String title, int bg, int textColor, float radiusDp) {
        TextView b = text(ctx, title, 13f, textColor, true);
        b.setGravity(Gravity.CENTER);
        b.setPadding(dp(ctx, 14), dp(ctx, 9), dp(ctx, 14), dp(ctx, 9));
        b.setBackground(rounded(ctx, bg, radiusDp, 0, 0));
        b.setClickable(true);
        b.setFocusable(true);
        return b;
    }

    static TextView secondaryButton(Context ctx, String title) {
        TextView b = text(ctx, title, 13f, TEXT, true);
        b.setGravity(Gravity.CENTER);
        b.setPadding(dp(ctx, 12), dp(ctx, 10), dp(ctx, 12), dp(ctx, 10));
        GradientDrawable bg = rounded(ctx, 0x99FFFFFF, 13f, 0x99FFFFFF, 1f);
        b.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33FFFFFF), bg, null));
        b.setClickable(true);
        b.setFocusable(true);
        return b;
    }

    static TextView primaryButton(Context ctx, String title) {
        TextView b = text(ctx, title, 16f, Color.WHITE, true);
        b.setGravity(Gravity.CENTER);
        b.setPadding(dp(ctx, 16), dp(ctx, 14), dp(ctx, 16), dp(ctx, 14));
        b.setShadowLayer(6f, 0f, 2f, 0x44000000);
        GradientDrawable bg = gradientRounded(ctx, new int[]{0xFF4C8DFF, 0xFF7B6CFF}, 16f);
        b.setBackground(new RippleDrawable(ColorStateList.valueOf(0x33FFFFFF), bg, null));
        b.setClickable(true);
        b.setFocusable(true);
        return b;
    }

    static LinearLayout.LayoutParams weightWithTopMargin(Context ctx, int topDp) {
        LinearLayout.LayoutParams lp = lpWeight();
        lp.topMargin = dp(ctx, topDp);
        return lp;
    }

    // ------------------------------------------------------------ 分段选择

    static final class Segmented extends LinearLayout {
        interface OnChange {
            void onChange(int index);
        }

        private final TextView[] tabs;
        private int selected;
        private OnChange listener;
        private final float radiusDp;

        Segmented(Context ctx, String[] items, int selected, OnChange listener) {
            super(ctx);
            this.listener = listener;
            this.selected = Math.max(0, Math.min(items.length - 1, selected));
            setOrientation(HORIZONTAL);
            setGravity(Gravity.CENTER_VERTICAL);
            setPadding(dp(ctx, 3), dp(ctx, 3), dp(ctx, 3), dp(ctx, 3));
            radiusDp = 12f;
            setBackground(rounded(ctx, 0x66FFFFFF, radiusDp, 0x80FFFFFF, 1f));
            tabs = new TextView[items.length];
            for (int i = 0; i < items.length; i++) {
                final int index = i;
                TextView tab = text(ctx, items[i], 13f, TEXT_SECONDARY, true);
                tab.setGravity(Gravity.CENTER);
                tab.setPadding(dp(ctx, 4), dp(ctx, 9), dp(ctx, 4), dp(ctx, 9));
                tab.setOnClickListener(v -> {
                    if (enabled) setSelectedIndex(index, true);
                });
                LayoutParams lp = new LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
                tabs[i] = tab;
                addView(tab, lp);
            }
            refresh();
        }

        private void refresh() {
            for (int i = 0; i < tabs.length; i++) {
                boolean active = i == selected;
                tabs[i].setTextColor(active ? Color.WHITE : TEXT_SECONDARY);
                if (active) {
                    tabs[i].setBackground(gradientRounded(getContext(),
                            new int[]{0xCC4C8DFF, 0xCC7468FF}, radiusDp - 2f));
                } else {
                    tabs[i].setBackground(null);
                }
            }
        }

        int getSelectedIndex() {
            return selected;
        }

        private boolean enabled = true;

        void setEnabledState(boolean enabled) {
            this.enabled = enabled;
            setAlpha(enabled ? 1f : 0.55f);
        }

        void setSelectedIndex(int index, boolean notify) {
            int clamped = Math.max(0, Math.min(tabs.length - 1, index));
            if (clamped == selected) {
                if (notify) refresh();
                return;
            }
            selected = clamped;
            refresh();
            if (notify && listener != null) listener.onChange(selected);
        }
    }

    // ------------------------------------------------------------ 下拉选择（统一弹窗列表）

    static final class Dropdown extends FrameLayout {
        interface OnSelected {
            void onSelected(int index);
        }

        private TextView valueLabel;
        private String[] items = new String[0];
        private int selected = 0;
        private OnSelected listener;
        private boolean enabled = true;

        Dropdown(Context ctx) {
            super(ctx);
            setBackground(rounded(ctx, 0x80FFFFFF, 12f, 0x80FFFFFF, 1f));
            setClickable(true);
            setFocusable(true);
            valueLabel = text(ctx, "", 13f, TEXT, false);
            valueLabel.setSingleLine(true);
            valueLabel.setEllipsize(TextUtils.TruncateAt.END);
            LayoutParams lp = new LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(ctx, 42));
            lp.setMargins(dp(ctx, 12), 0, dp(ctx, 26), 0);
            valueLabel.setGravity(Gravity.CENTER_VERTICAL);
            addView(valueLabel, lp);
            TextView arrow = text(ctx, "▾", 13f, TEXT_SECONDARY, false);
            LayoutParams ap = new LayoutParams(dp(ctx, 18), ViewGroup.LayoutParams.WRAP_CONTENT);
            ap.gravity = Gravity.END | Gravity.CENTER_VERTICAL;
            ap.rightMargin = dp(ctx, 10);
            addView(arrow, ap);
            setOnClickListener(v -> {
                if (!enabled || items.length == 0) return;
                new AlertDialog.Builder(getContext())
                        .setTitle("请选择")
                        .setItems(items, (dialog, which) -> setSelectedIndex(which, true))
                        .setNegativeButton("取消", null)
                        .show();
            });
        }

        void setOnSelected(OnSelected listener) {
            this.listener = listener;
        }

        void setItems(String[] newItems, int select) {
            items = newItems == null ? new String[0] : newItems;
            selected = Math.max(0, Math.min(items.length - 1, select));
            valueLabel.setText(items.length == 0 ? "" : items[selected]);
        }

        void setSelectedIndex(int index, boolean notify) {
            if (items.length == 0) return;
            int clamped = Math.max(0, Math.min(items.length - 1, index));
            selected = clamped;
            valueLabel.setText(items[selected]);
            if (notify && listener != null) listener.onSelected(selected);
        }

        int getSelectedIndex() {
            return selected;
        }

        @Override public void setEnabled(boolean enabled) {
            this.enabled = enabled;
            setAlpha(enabled ? 1f : 0.55f);
            setClickable(enabled);
        }
    }

    // ------------------------------------------------------------ 底部状态条（文案变更从下往上滚动）

    static final class StatusTicker extends FrameLayout {
        private final TextView label;
        private String current = "";
        private boolean animate = true;

        StatusTicker(Context ctx) {
            super(ctx);
            setBackground(rounded(ctx, 0xB3FFFFFF, 13f, 0x99FFFFFF, 1f));
            setClipChildren(true);
            label = text(ctx, "", 12f, TEXT_SECONDARY, false);
            label.setSingleLine(true);
            label.setEllipsize(TextUtils.TruncateAt.END);
            label.setGravity(Gravity.CENTER_VERTICAL);
            LayoutParams lp = new LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(ctx, 32));
            lp.leftMargin = dp(ctx, 14);
            lp.rightMargin = dp(ctx, 14);
            label.setLayoutParams(lp);
            addView(label);
            setMinimumHeight(dp(ctx, 32));
        }

        void setText(String text) {
            String value = text == null ? "" : text;
            if (value.equals(current)) return;
            current = value;
            label.animate().cancel();
            if (!animate || label.getHeight() == 0) {
                label.setText(value);
                label.setAlpha(1f);
                label.setTranslationY(0f);
                return;
            }
            float dist = dp(getContext(), 16);
            label.animate()
                    .translationY(-dist).alpha(0f).setDuration(140)
                    .withEndAction(() -> {
                        label.setText(value);
                        label.setTranslationY(dist);
                        label.setAlpha(0f);
                        label.animate().translationY(0f).alpha(1f).setDuration(180).start();
                    }).start();
        }

        void setTextImmediately(String text) {
            String value = text == null ? "" : text;
            current = value;
            label.animate().cancel();
            label.setText(value);
            label.setAlpha(1f);
            label.setTranslationY(0f);
        }
    }
}
