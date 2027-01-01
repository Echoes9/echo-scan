package com.echoes9.echoscan;

import android.os.Bundle;
import android.text.Editable;
import android.text.InputType;
import android.text.TextWatcher;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import androidx.appcompat.app.AppCompatActivity;

import com.google.android.material.card.MaterialCardView;

import java.util.Date;

/** 设置：保存整理方式、项目名、命名规则与效果预览。 */
public class SettingsActivity extends AppCompatActivity {
    private Ui.Segmented organizeSeg;
    private EditText projectEdit;
    private View projectRow;
    private Ui.Dropdown presetDropdown;
    private EditText templateEdit;
    private View templateRow;
    private TextView previewLocation, previewFiles;

    private int customIndex;
    private boolean restoring = false;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Ui.setupWindow(this);
        customIndex = OutputSettings.PRESET_TITLES.length;
        buildUi();
        loadSettings();
    }

    private void buildUi() {
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundResource(R.drawable.bg_gradient);
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        LinearLayout content = Ui.vertical(this);
        int padH = Ui.dp(this, 18);
        content.setPadding(padH, Ui.dp(this, 10), padH, Ui.dp(this, 22));
        scroll.addView(content);
        root.addView(scroll, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        setContentView(root);
        Ui.applyInsets(root);

        LinearLayout header = Ui.horizontal(this);
        TextView back = Ui.secondaryButton(this, "返回");
        back.setOnClickListener(v -> finish());
        header.addView(back);
        TextView title = Ui.text(this, "设置", 20f, Ui.TEXT, true);
        LinearLayout.LayoutParams titleLp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        titleLp.leftMargin = Ui.dp(this, 12);
        header.addView(title, titleLp);
        TextView version = Ui.text(this, "v1.0.0", 11f, Ui.TEXT_SECONDARY, true);
        version.setPadding(Ui.dp(this, 9), Ui.dp(this, 4), Ui.dp(this, 9), Ui.dp(this, 4));
        version.setBackground(Ui.rounded(this, 0x66FFFFFF, 9f, 0x80FFFFFF, 1f));
        header.addView(version);
        content.addView(header);

        MaterialCardView card = Ui.glassCard(this);
        LinearLayout inner = Ui.vertical(this);
        inner.addView(Ui.sectionTitle(this, "保存与命名"));

        organizeSeg = new Ui.Segmented(this, new String[]{"不新建", "按日期", "按项目"}, 0, index -> {
            updateProjectVisibility();
            updatePreview();
        });
        inner.addView(row("整理方式", organizeSeg, 14));

        projectEdit = makeEdit("项目名称（用于子文件夹与 {project} 占位符）", false);
        projectRow = row("项目名称", projectEdit, 10);
        inner.addView(projectRow);

        presetDropdown = new Ui.Dropdown(this);
        String[] presetTitles = new String[OutputSettings.PRESET_TITLES.length + 1];
        System.arraycopy(OutputSettings.PRESET_TITLES, 0, presetTitles, 0, OutputSettings.PRESET_TITLES.length);
        presetTitles[customIndex] = OutputSettings.CUSTOM_TITLE;
        presetDropdown.setItems(presetTitles, 0);
        presetDropdown.setOnSelected(index -> {
            if (restoring) return;
            if (index == customIndex) {
                if (templateEdit.getText().toString().trim().isEmpty()) {
                    templateEdit.setText(OutputSettings.DEFAULT_TEMPLATE);
                }
            }
            updateTemplateVisibility();
            updatePreview();
        });
        inner.addView(row("命名规则", presetDropdown, 12));

        templateEdit = makeEdit("例如 scan-{date}-{seq}", false);
        templateEdit.addTextChangedListener(new TextWatcher() {
            @Override public void beforeTextChanged(CharSequence s, int start, int count, int after) {}
            @Override public void onTextChanged(CharSequence s, int start, int before, int count) {}
            @Override public void afterTextChanged(Editable s) {
                if (!restoring) updatePreview();
            }
        });
        templateRow = row("自定义模板", templateEdit, 10);
        inner.addView(templateRow);

        TextView help = Ui.text(this, OutputSettings.PLACEHOLDER_HELP, 11.5f, Ui.TEXT_SECONDARY, false);
        help.setLineSpacing(Ui.dp(this, 2), 1f);
        LinearLayout.LayoutParams helpLp = Ui.lpMatchWrap();
        helpLp.topMargin = Ui.dp(this, 12);
        inner.addView(help, helpLp);

        MaterialCardView previewCard = new MaterialCardView(this);
        previewCard.setCardBackgroundColor(0x52FFFFFF);
        previewCard.setRadius(Ui.dp(this, 14));
        previewCard.setStrokeColor(0x66FFFFFF);
        previewCard.setStrokeWidth(Ui.dp(this, 1));
        previewCard.setCardElevation(0f);
        previewCard.setContentPadding(Ui.dp(this, 12), Ui.dp(this, 10), Ui.dp(this, 12), Ui.dp(this, 10));
        LinearLayout previewInner = Ui.vertical(this);
        previewInner.addView(Ui.text(this, "效果示例（3 页 · 300 dpi · 彩色 · 进稿器）", 11.5f, Ui.TEXT_SECONDARY, true));
        previewLocation = Ui.text(this, "", 12.5f, Ui.TEXT, false);
        previewLocation.setLineSpacing(Ui.dp(this, 2), 1f);
        LinearLayout.LayoutParams plLp = Ui.lpMatchWrap();
        plLp.topMargin = Ui.dp(this, 8);
        previewInner.addView(previewLocation, plLp);
        previewFiles = Ui.text(this, "", 12.5f, Ui.TEXT, false);
        previewFiles.setLineSpacing(Ui.dp(this, 2), 1f);
        LinearLayout.LayoutParams pfLp = Ui.lpMatchWrap();
        pfLp.topMargin = Ui.dp(this, 4);
        previewInner.addView(previewFiles, pfLp);
        previewCard.addView(previewInner);
        LinearLayout.LayoutParams pcLp = Ui.lpMatchWrap();
        pcLp.topMargin = Ui.dp(this, 12);
        inner.addView(previewCard, pcLp);

        card.addView(inner);
        LinearLayout.LayoutParams cardLp = Ui.lpMatchWrap();
        cardLp.topMargin = Ui.dp(this, 14);
        card.setLayoutParams(cardLp);
        content.addView(card);

        TextView save = Ui.primaryButton(this, "保存设置");
        LinearLayout.LayoutParams saveLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(this, 52));
        saveLp.topMargin = Ui.dp(this, 16);
        save.setLayoutParams(saveLp);
        save.setOnClickListener(v -> saveAndFinish());
        content.addView(save);

        TextView note = Ui.text(this, "保存位置固定为系统「文档/ECHO扫描」，无需存储权限（Android 10 及以上）。", 11.5f,
                Ui.TEXT_SECONDARY, false);
        note.setGravity(Gravity.CENTER);
        LinearLayout.LayoutParams noteLp = Ui.lpMatchWrap();
        noteLp.topMargin = Ui.dp(this, 12);
        content.addView(note, noteLp);
    }

    private EditText makeEdit(String hint, boolean numeric) {
        EditText edit = new EditText(this);
        edit.setHint(hint);
        edit.setTextSize(13f);
        edit.setTextColor(Ui.TEXT);
        edit.setHintTextColor(0xFF9AA3B4);
        edit.setSingleLine(true);
        edit.setPadding(Ui.dp(this, 12), Ui.dp(this, 10), Ui.dp(this, 12), Ui.dp(this, 10));
        edit.setBackground(Ui.rounded(this, 0x99FFFFFF, 12f, 0x80FFFFFF, 1f));
        edit.setInputType(InputType.TYPE_CLASS_TEXT | (numeric ? InputType.TYPE_CLASS_NUMBER : 0));
        return edit;
    }

    private LinearLayout row(String label, View control, int topDp) {
        LinearLayout row = Ui.horizontal(this);
        LinearLayout.LayoutParams rowLp = Ui.lpMatchWrap();
        rowLp.topMargin = Ui.dp(this, topDp);
        row.setLayoutParams(rowLp);
        row.addView(Ui.label(this, label));
        boolean isDropdown = control instanceof Ui.Dropdown;
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0,
                isDropdown ? Ui.dp(this, 42) : ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        control.setLayoutParams(lp);
        row.addView(control);
        return row;
    }

    private void loadSettings() {
        restoring = true;
        OutputSettings settings = OutputSettings.load(this);
        int seg = 0;
        if ("date".equals(settings.mode)) seg = 1;
        else if ("project".equals(settings.mode)) seg = 2;
        organizeSeg.setSelectedIndex(seg, false);
        projectEdit.setText(settings.projectName);
        int preset = settings.matchingPreset();
        if (preset >= 0) {
            presetDropdown.setSelectedIndex(preset, false);
        } else {
            presetDropdown.setSelectedIndex(customIndex, false);
            templateEdit.setText(settings.effectiveTemplate());
        }
        restoring = false;
        updateProjectVisibility();
        updateTemplateVisibility();
        updatePreview();
    }

    private void updateProjectVisibility() {
        projectRow.setVisibility(organizeSeg.getSelectedIndex() == 2 ? View.VISIBLE : View.GONE);
    }

    private void updateTemplateVisibility() {
        templateRow.setVisibility(presetDropdown.getSelectedIndex() == customIndex ? View.VISIBLE : View.GONE);
    }

    private OutputSettings currentSettings() {
        OutputSettings s = new OutputSettings();
        int seg = organizeSeg.getSelectedIndex();
        s.mode = seg == 1 ? "date" : (seg == 2 ? "project" : "none");
        s.projectName = projectEdit.getText().toString().trim();
        int preset = presetDropdown.getSelectedIndex();
        if (preset >= 0 && preset < OutputSettings.PRESET_TEMPLATES.length) {
            s.template = OutputSettings.PRESET_TEMPLATES[preset];
        } else {
            String t = templateEdit.getText().toString().trim();
            s.template = t.isEmpty() ? OutputSettings.DEFAULT_TEMPLATE : t;
        }
        return s;
    }

    private void updatePreview() {
        OutputSettings s = currentSettings();
        String[] lines = OutputSettings.previewLines(this, s);
        previewLocation.setText("保存位置：" + lines[0]);
        previewFiles.setText("文件名：" + lines[1]);
    }

    private void saveAndFinish() {
        OutputSettings s = currentSettings();
        if ("project".equals(s.mode) && s.projectName.isEmpty()) {
            Toast.makeText(this, "按项目整理时请填写项目名称", Toast.LENGTH_SHORT).show();
            projectEdit.requestFocus();
            return;
        }
        s.save(this);
        Toast.makeText(this, "设置已保存", Toast.LENGTH_SHORT).show();
        finish();
    }
}
