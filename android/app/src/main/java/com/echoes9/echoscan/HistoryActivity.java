package com.echoes9.echoscan;

import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import androidx.appcompat.app.AlertDialog;
import androidx.appcompat.app.AppCompatActivity;

import com.google.android.material.card.MaterialCardView;
import com.google.android.material.dialog.MaterialAlertDialogBuilder;

import java.util.List;

/** 扫描历史列表：点击记录打开文件；记录只存路径，不复制文件。 */
public class HistoryActivity extends AppCompatActivity {
    private LinearLayout listContainer;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Ui.setupWindow(this);
        buildUi();
        reload();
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
        TextView title = Ui.text(this, "扫描历史", 20f, Ui.TEXT, true);
        LinearLayout.LayoutParams titleLp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        titleLp.leftMargin = Ui.dp(this, 12);
        header.addView(title, titleLp);
        TextView clear = Ui.secondaryButton(this, "清空");
        clear.setOnClickListener(v -> confirmClear());
        header.addView(clear);
        content.addView(header);

        listContainer = Ui.vertical(this);
        LinearLayout.LayoutParams lp = Ui.lpMatchWrap();
        lp.topMargin = Ui.dp(this, 6);
        content.addView(listContainer, lp);
    }

    private void reload() {
        listContainer.removeAllViews();
        List<HistoryStore.Entry> entries = HistoryStore.load(this);
        if (entries.isEmpty()) {
            MaterialCardView card = Ui.glassCard(this);
            TextView empty = Ui.text(this, "暂无扫描记录\n完成一次扫描并保存后会显示在这里", 13f, Ui.TEXT_SECONDARY, false);
            empty.setGravity(Gravity.CENTER);
            empty.setPadding(Ui.dp(this, 8), Ui.dp(this, 26), Ui.dp(this, 8), Ui.dp(this, 26));
            card.addView(empty);
            LinearLayout.LayoutParams lp = Ui.lpMatchWrap();
            lp.topMargin = Ui.dp(this, 12);
            card.setLayoutParams(lp);
            listContainer.addView(card);
            return;
        }
        for (HistoryStore.Entry e : entries) {
            MaterialCardView card = Ui.glassCard(this);
            LinearLayout inner = Ui.vertical(this);
            LinearLayout topRow = Ui.horizontal(this);
            topRow.addView(Ui.text(this, e.dateText(), 11.5f, Ui.TEXT_SECONDARY, false), Ui.lpWeight());
            TextView badge = Ui.text(this, e.formatName(), 10.5f, Ui.ACCENT, true);
            badge.setPadding(Ui.dp(this, 8), Ui.dp(this, 2), Ui.dp(this, 8), Ui.dp(this, 2));
            badge.setBackground(Ui.rounded(this, 0x334C8DFF, 8f, 0, 0));
            topRow.addView(badge);
            inner.addView(topRow);

            String fileName = e.firstName();
            if (e.names.size() > 1) fileName += " 等 " + e.names.size() + " 个文件";
            TextView name = Ui.text(this, fileName, 14f, Ui.TEXT, true);
            name.setSingleLine(true);
            name.setEllipsize(android.text.TextUtils.TruncateAt.MIDDLE);
            LinearLayout.LayoutParams nameLp = Ui.lpMatchWrap();
            nameLp.topMargin = Ui.dp(this, 8);
            inner.addView(name, nameLp);

            TextView summary = Ui.text(this, e.summary(), 12f, Ui.TEXT_SECONDARY, false);
            LinearLayout.LayoutParams sumLp = Ui.lpMatchWrap();
            sumLp.topMargin = Ui.dp(this, 5);
            inner.addView(summary, sumLp);
            card.addView(inner);
            card.setOnClickListener(v -> openEntry(e));

            LinearLayout.LayoutParams cardLp = Ui.lpMatchWrap();
            cardLp.topMargin = Ui.dp(this, 10);
            card.setLayoutParams(cardLp);
            listContainer.addView(card);
        }
    }

    private void confirmClear() {
        new MaterialAlertDialogBuilder(this)
                .setTitle("清空扫描历史？")
                .setMessage("只清空历史记录，已保存在「文档/ECHO扫描」中的文件不会被删除。")
                .setPositiveButton("清空", (d, w) -> {
                    HistoryStore.clear(this);
                    reload();
                })
                .setNegativeButton("取消", null)
                .show();
    }

    private void openEntry(HistoryStore.Entry e) {
        if (e.uris.isEmpty()) {
            Toast.makeText(this, "这条记录没有可打开的文件", Toast.LENGTH_SHORT).show();
            return;
        }
        if (e.uris.size() == 1) {
            openFile(e.uris.get(0), e.names.isEmpty() ? "scan" : e.names.get(0));
            return;
        }
        String[] labels = new String[e.uris.size()];
        for (int i = 0; i < labels.length; i++) {
            labels[i] = i < e.names.size() ? e.names.get(i) : "文件 " + (i + 1);
        }
        new MaterialAlertDialogBuilder(this)
                .setTitle("打开哪个文件？")
                .setItems(labels, (d, which) -> openFile(e.uris.get(which), labels[which]))
                .setNegativeButton("取消", null)
                .show();
    }

    private void openFile(String uriText, String name) {
        String lower = name.toLowerCase();
        String mime;
        if (lower.endsWith(".pdf")) mime = "application/pdf";
        else if (lower.endsWith(".png")) mime = "image/png";
        else mime = "image/jpeg";
        try {
            Intent intent = new Intent(Intent.ACTION_VIEW);
            intent.setDataAndType(Uri.parse(uriText), mime);
            intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            startActivity(intent);
        } catch (Exception e) {
            Toast.makeText(this, "没有可以打开该文件的应用", Toast.LENGTH_SHORT).show();
        }
    }
}
