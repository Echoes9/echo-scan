package com.echoes9.echoscan;

import android.Manifest;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Typeface;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import androidx.annotation.NonNull;
import androidx.appcompat.app.AlertDialog;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.app.ActivityCompat;
import androidx.core.content.ContextCompat;

import com.google.android.material.dialog.MaterialAlertDialogBuilder;

import java.io.File;
import java.util.ArrayList;
import java.util.Date;
import java.util.List;
import java.util.Locale;

public class MainActivity extends AppCompatActivity {
    static final int[] DPI_VALUES = {75, 100, 150, 200, 300, 600, 1200};
    private static final String[] DPI_TITLES = {"75 dpi", "100 dpi", "150 dpi", "200 dpi", "300 dpi", "600 dpi", "1200 dpi"};
    private static final String[] PAPER_TITLES = ScanModels.PaperSize.titles();
    private static final String[] FORMATS = {"PDF", "JPEG", "PNG"};
    private static final String[] COLORS = {"color", "gray", "lineart"};
    private static final int REQUEST_STORAGE = 901;

    private Ui.Dropdown deviceDropdown, paperDropdown, dpiDropdown, formatDropdown;
    private Ui.Segmented sourceSeg, colorSeg;
    private Ui.StatusTicker statusTicker;
    private TextView devicePill, scanButton, destinationLabel;
    private TextView refreshButton;

    private final List<ScanModels.ScanDevice> devices = new ArrayList<>();
    private ScanModels.ScanDevice selectedDevice;
    private boolean discovering = false;
    private boolean scanning = false;
    private boolean saving = false;
    private ScanModels.PendingScan pending;
    private int manualIndex = 0;

    private final Handler main = new Handler(Looper.getMainLooper());
    private final java.util.concurrent.ExecutorService io = java.util.concurrent.Executors.newSingleThreadExecutor();
    private int hintIndex = 0;
    private OutputSettings outputSettings;
    private SharedPreferences prefs;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        Ui.setupWindow(this);
        ImagePipeline.purgeStale(getApplicationContext());
        prefs = OutputSettings.prefs(this);
        outputSettings = OutputSettings.load(this);
        buildUi();
        restoreUiPrefs();
        refreshHints();
        startDiscovery();

        main.postDelayed(new Runnable() {
            @Override public void run() {
                if (!scanning && !saving && !discovering && pending == null && selectedDevice != null) {
                    List<String> hints = buildHints();
                    if (!hints.isEmpty()) {
                        statusTicker.setText(hints.get(hintIndex % hints.size()));
                        hintIndex++;
                    }
                }
                main.postDelayed(this, 3800);
            }
        }, 3800);
    }

    @Override
    protected void onResume() {
        super.onResume();
        outputSettings = OutputSettings.load(this);
        updateDestinationLabel();
    }

    @Override
    protected void onDestroy() {
        super.onDestroy();
        main.removeCallbacksAndMessages(null);
        if (isFinishing()) {
            if (pending != null) {
                ImagePipeline.removeStageDir(pending.stageDir);
                pending = null;
            }
            io.shutdownNow();
        }
    }

    // ------------------------------------------------------------ UI 构建

    private void buildUi() {
        FrameLayout root = new FrameLayout(this);
        root.setBackgroundResource(R.drawable.bg_gradient);
        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
        LinearLayout content = Ui.vertical(this);
        int padH = Ui.dp(this, 18);
        content.setPadding(padH, Ui.dp(this, 10), padH, Ui.dp(this, 22));
        scroll.addView(content, new ScrollView.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        root.addView(scroll, new FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        setContentView(root);
        Ui.applyInsets(root);

        // 标题
        LinearLayout header = Ui.horizontal(this);
        LinearLayout titles = Ui.vertical(this);
        TextView title = Ui.text(this, "ECHO 扫描", 26f, Ui.TEXT, true);
        titles.addView(title);
        TextView subtitle = Ui.text(this, "局域网扫描仪扫描工具", 12f, Ui.TEXT_SECONDARY, false);
        LinearLayout.LayoutParams subLp = Ui.lpMatchWrap();
        subLp.topMargin = Ui.dp(this, 5);
        titles.addView(subtitle, subLp);
        header.addView(titles, Ui.lpWeight());
        TextView version = Ui.text(this, "v1.0.0", 11f, Ui.TEXT_SECONDARY, true);
        version.setPadding(Ui.dp(this, 9), Ui.dp(this, 4), Ui.dp(this, 9), Ui.dp(this, 4));
        version.setBackground(Ui.rounded(this, 0x66FFFFFF, 9f, 0x80FFFFFF, 1f));
        header.addView(version);
        content.addView(header);

        // 扫描仪卡片
        com.google.android.material.card.MaterialCardView deviceCard = Ui.glassCard(this);
        LinearLayout deviceInner = Ui.vertical(this);
        LinearLayout deviceTop = Ui.horizontal(this);
        deviceTop.addView(Ui.sectionTitle(this, "扫描仪"), Ui.lpWeight());
        devicePill = Ui.text(this, "正在搜索…", 11f, Ui.ORANGE, true);
        devicePill.setPadding(Ui.dp(this, 9), Ui.dp(this, 4), Ui.dp(this, 9), Ui.dp(this, 4));
        devicePill.setBackground(Ui.rounded(this, 0x66FFFFFF, 9f, 0, 0));
        deviceTop.addView(devicePill);
        deviceInner.addView(deviceTop);

        LinearLayout deviceRow = Ui.horizontal(this);
        LinearLayout.LayoutParams deviceRowLp = Ui.lpMatchWrap();
        deviceRowLp.topMargin = Ui.dp(this, 11);
        deviceDropdown = new Ui.Dropdown(this);
        deviceDropdown.setLayoutParams(new LinearLayout.LayoutParams(0, Ui.dp(this, 42), 1f));
        deviceDropdown.setItems(new String[]{"正在搜索扫描仪…", "手动输入地址…"}, 0);
        manualIndex = 1;
        deviceDropdown.setOnSelected(this::onDeviceSelected);
        deviceRow.addView(deviceDropdown);
        refreshButton = Ui.secondaryButton(this, "刷新");
        LinearLayout.LayoutParams refreshLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT, Ui.dp(this, 42));
        refreshLp.leftMargin = Ui.dp(this, 8);
        refreshButton.setLayoutParams(refreshLp);
        refreshButton.setOnClickListener(v -> {
            if (!discovering && !scanning && !saving) startDiscovery();
        });
        deviceRow.addView(refreshButton);
        deviceInner.addView(deviceRow, deviceRowLp);
        deviceCard.addView(deviceInner);
        LinearLayout.LayoutParams cardLp = Ui.lpMatchWrap();
        cardLp.topMargin = Ui.dp(this, 14);
        deviceCard.setLayoutParams(cardLp);
        content.addView(deviceCard);

        // 参数卡片
        com.google.android.material.card.MaterialCardView paramsCard = Ui.glassCard(this);
        LinearLayout params = Ui.vertical(this);
        params.addView(Ui.sectionTitle(this, "扫描参数"));

        sourceSeg = new Ui.Segmented(this, new String[]{"平板", "进稿器"}, 0, index -> {
            saveUiPrefs();
            refreshHints();
        });
        params.addView(labeledRow("来源", sourceSeg, 12));

        paperDropdown = new Ui.Dropdown(this);
        paperDropdown.setItems(PAPER_TITLES, 0);
        paperDropdown.setOnSelected(index -> saveUiPrefs());
        params.addView(labeledRow("纸张", paperDropdown, 10));

        colorSeg = new Ui.Segmented(this, new String[]{"彩色", "灰度", "黑白"}, 0, index -> {
            saveUiPrefs();
            refreshHints();
        });
        params.addView(labeledRow("色彩", colorSeg, 10));

        dpiDropdown = new Ui.Dropdown(this);
        dpiDropdown.setItems(DPI_TITLES, 4);
        dpiDropdown.setOnSelected(index -> {
            saveUiPrefs();
            refreshHints();
        });
        params.addView(labeledRow("质量", dpiDropdown, 10));

        formatDropdown = new Ui.Dropdown(this);
        formatDropdown.setItems(FORMATS, 0);
        formatDropdown.setOnSelected(index -> saveUiPrefs());
        params.addView(labeledRow("格式", formatDropdown, 10));

        destinationLabel = Ui.text(this, "", 12.5f, Ui.TEXT_SECONDARY, false);
        destinationLabel.setOnClickListener(v -> startActivity(new Intent(this, SettingsActivity.class)));
        params.addView(labeledRowView("保存到", destinationLabel, 10));

        paramsCard.addView(params);
        LinearLayout.LayoutParams paramsLp = Ui.lpMatchWrap();
        paramsLp.topMargin = Ui.dp(this, 12);
        paramsCard.setLayoutParams(paramsLp);
        content.addView(paramsCard);

        scanButton = Ui.primaryButton(this, "开始扫描");
        LinearLayout.LayoutParams scanLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(this, 52));
        scanLp.topMargin = Ui.dp(this, 16);
        scanButton.setLayoutParams(scanLp);
        scanButton.setOnClickListener(v -> startScan());
        content.addView(scanButton);

        LinearLayout secondary = Ui.horizontal(this);
        LinearLayout.LayoutParams secLp = Ui.lpMatchWrap();
        secLp.topMargin = Ui.dp(this, 10);
        TextView historyBtn = Ui.secondaryButton(this, "扫描历史");
        historyBtn.setLayoutParams(new LinearLayout.LayoutParams(0, Ui.dp(this, 42), 1f));
        historyBtn.setOnClickListener(v -> startActivity(new Intent(this, HistoryActivity.class)));
        secondary.addView(historyBtn);
        TextView settingsBtn = Ui.secondaryButton(this, "设置");
        LinearLayout.LayoutParams settingsLp = new LinearLayout.LayoutParams(0, Ui.dp(this, 42), 1f);
        settingsLp.leftMargin = Ui.dp(this, 10);
        settingsBtn.setLayoutParams(settingsLp);
        settingsBtn.setOnClickListener(v -> startActivity(new Intent(this, SettingsActivity.class)));
        secondary.addView(settingsBtn);
        content.addView(secondary, secLp);

        statusTicker = new Ui.StatusTicker(this);
        LinearLayout.LayoutParams tickerLp = new LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(this, 32));
        tickerLp.topMargin = Ui.dp(this, 12);
        statusTicker.setLayoutParams(tickerLp);
        statusTicker.setTextImmediately("正在搜索局域网扫描仪…");
        content.addView(statusTicker);
    }

    private LinearLayout labeledRow(String label, View control, int topDp) {
        return labeledRowView(label, control, topDp);
    }

    private LinearLayout labeledRowView(String label, View control, int topDp) {
        LinearLayout row = Ui.horizontal(this);
        LinearLayout.LayoutParams rowLp = Ui.lpMatchWrap();
        rowLp.topMargin = Ui.dp(this, topDp);
        row.setLayoutParams(rowLp);
        row.addView(Ui.label(this, label));
        boolean isControl = !(control instanceof TextView);
        LinearLayout.LayoutParams lp = isControl
                ? new LinearLayout.LayoutParams(0, Ui.dp(this, 42), 1f)
                : new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
        control.setLayoutParams(lp);
        row.addView(control);
        return row;
    }

    // ------------------------------------------------------------ 配置恢复与保存

    private void restoreUiPrefs() {
        String source = prefs.getString("echo.scan.source", "platen");
        sourceSeg.setSelectedIndex("adf".equals(source) ? 1 : 0, false);
        String color = prefs.getString("echo.scan.color", "color");
        int colorIdx = 0;
        if ("gray".equals(color)) colorIdx = 1;
        else if ("lineart".equals(color)) colorIdx = 2;
        colorSeg.setSelectedIndex(colorIdx, false);
        paperDropdown.setSelectedIndex(ScanModels.PaperSize.indexOf(prefs.getString("echo.scan.paper", "a4")), false);
        int dpi = prefs.getInt("echo.scan.dpiValue", 300);
        int dpiIdx = 0;
        int bestDist = Integer.MAX_VALUE;
        for (int i = 0; i < DPI_VALUES.length; i++) {
            int dist = Math.abs(DPI_VALUES[i] - dpi);
            if (dist < bestDist) { bestDist = dist; dpiIdx = i; }
        }
        dpiDropdown.setSelectedIndex(dpiIdx, false);
        formatDropdown.setSelectedIndex(Math.max(0, Math.min(2, prefs.getInt("echo.scan.formatIndex", 0))), false);
        updateDestinationLabel();
    }

    private void saveUiPrefs() {
        prefs.edit()
                .putString("echo.scan.source", currentSource())
                .putString("echo.scan.color", currentColor())
                .putString("echo.scan.paper", ScanModels.PaperSize.ALL[paperDropdown.getSelectedIndex()].id)
                .putInt("echo.scan.dpiValue", DPI_VALUES[dpiDropdown.getSelectedIndex()])
                .putInt("echo.scan.formatIndex", formatDropdown.getSelectedIndex())
                .apply();
    }

    private String currentSource() { return sourceSeg.getSelectedIndex() == 1 ? "adf" : "platen"; }
    private String currentColor() { return COLORS[Math.max(0, Math.min(2, colorSeg.getSelectedIndex()))]; }
    private int currentDpi() { return DPI_VALUES[Math.max(0, Math.min(DPI_VALUES.length - 1, dpiDropdown.getSelectedIndex()))]; }
    private String currentFormat() { return new String[]{"pdf", "jpg", "png"}[Math.max(0, Math.min(2, formatDropdown.getSelectedIndex()))]; }

    private ScanModels.ScanOptions currentOptions() {
        ScanModels.ScanOptions o = new ScanModels.ScanOptions();
        o.source = currentSource();
        o.color = currentColor();
        o.dpi = currentDpi();
        o.format = currentFormat();
        o.paperSize = ScanModels.PaperSize.ALL[paperDropdown.getSelectedIndex()].id;
        return o;
    }

    private void updateDestinationLabel() {
        if (destinationLabel == null) return;
        String modeText;
        if ("date".equals(outputSettings.mode)) modeText = "按日期整理";
        else if ("project".equals(outputSettings.mode)) modeText = "按项目整理";
        else modeText = "不新建子文件夹";
        destinationLabel.setText(outputSettings.destinationDisplay(new Date()) + " · " + modeText);
    }

    // ------------------------------------------------------------ 提示轮播

    private void refreshHints() {
        hintIndex = 0;
    }

    private List<String> buildHints() {
        List<String> hints = new ArrayList<>();
        if ("adf".equals(currentSource()) && "color".equals(currentColor()) && currentDpi() >= 300) {
            hints.add("进稿器彩色扫描较慢，建议 150 dpi 或改用 300 dpi 灰度");
        }
        if (currentDpi() >= 600) {
            hints.add("高分辨率单页体积较大，请耐心等待并留意设备存储空间");
        }
        hints.add("提示：可在「设置」中按日期或项目整理，并自定义扫描件命名规则");
        hints.add("提示：进稿器多页扫描会自动合并为一个 PDF");
        hints.add("提示：找不到扫描仪时，可在扫描仪列表底部选择「手动输入地址…」");
        return hints;
    }

    private void setDevicePill(String text, int color) {
        devicePill.setText(text);
        devicePill.setTextColor(color);
    }

    // ------------------------------------------------------------ 设备发现

    private void startDiscovery() {
        if (discovering || scanning || saving) return;
        discovering = true;
        selectedDevice = null;
        devices.clear();
        setDevicePill("正在搜索…", Ui.ORANGE);
        deviceDropdown.setItems(new String[]{"正在搜索扫描仪…", "手动输入地址…"}, 0);
        manualIndex = 1;
        statusTicker.setText("正在搜索局域网扫描仪…");
        updateScanButton();
        updateControlsEnabled();
        io.execute(() -> {
            List<ScanModels.ScanDevice> found = Discovery.discoverBlocking(getApplicationContext(),
                    msg -> main.post(() -> { if (!isFinishing()) statusTicker.setText(msg); }));
            main.post(() -> { if (!isFinishing()) applyDiscovered(found); });
        });
    }

    private void applyDiscovered(List<ScanModels.ScanDevice> found) {
        discovering = false;
        devices.clear();
        if (found != null) devices.addAll(found);
        if (devices.isEmpty()) {
            selectedDevice = null;
            deviceDropdown.setItems(new String[]{"未发现扫描仪", "手动输入地址…"}, 0);
            manualIndex = 1;
            setDevicePill("未发现扫描仪", Ui.ORANGE);
            statusTicker.setText("未发现扫描仪：可在列表底部选择「手动输入地址…」");
            updateScanButton();
            updateControlsEnabled();
            return;
        }
        String preferHost = prefs.getString("echo.scan.deviceHost", "");
        int select = 0;
        for (int i = 0; i < devices.size(); i++) {
            if (devices.get(i).host.equals(preferHost)) { select = i; break; }
        }
        rebuildDeviceDropdown(select);
        selectedDevice = devices.get(select);
        prefs.edit().putString("echo.scan.deviceHost", selectedDevice.host).apply();
        setDevicePill("已发现 " + devices.size() + " 台扫描仪", Ui.GREEN);
        statusTicker.setText("准备就绪");
        updateScanButton();
        updateControlsEnabled();
    }

    private void rebuildDeviceDropdown(int select) {
        List<String> names = new ArrayList<>();
        for (ScanModels.ScanDevice d : devices) names.add(d.displayName());
        manualIndex = names.size();
        names.add("手动输入地址…");
        deviceDropdown.setItems(names.toArray(new String[0]), select);
    }

    private void onDeviceSelected(int index) {
        if (index == manualIndex) {
            int restore = 0;
            if (!devices.isEmpty() && selectedDevice != null) {
                for (int i = 0; i < devices.size(); i++) {
                    if (devices.get(i).host.equals(selectedDevice.host)) { restore = i; break; }
                }
            }
            deviceDropdown.setSelectedIndex(restore, false);
            showManualDialog();
            return;
        }
        if (devices.isEmpty() || index < 0 || index >= devices.size()) return;
        selectedDevice = devices.get(index);
        prefs.edit().putString("echo.scan.deviceHost", selectedDevice.host).apply();
        statusTicker.setText("准备就绪");
        updateScanButton();
    }

    private void showManualDialog() {
        EditText input = new EditText(this);
        input.setSingleLine(true);
        input.setInputType(InputType.TYPE_CLASS_TEXT);
        input.setHint("192.168.1.50 或 printer.local:8080");
        input.setText(prefs.getString("echo.scan.manualAddress", ""));
        FrameLayout box = new FrameLayout(this);
        int pad = Ui.dp(this, 20);
        box.setPadding(pad, Ui.dp(this, 4), pad, 0);
        box.addView(input);
        AlertDialog dialog = new MaterialAlertDialogBuilder(this)
                .setTitle("手动输入扫描仪地址")
                .setMessage("输入 IP 或主机名，可加端口。例如 192.168.1.50、192.168.1.50:8080 或 printer.local")
                .setView(box)
                .setPositiveButton("连接", null)
                .setNegativeButton("取消", null)
                .create();
        dialog.setOnShowListener(d -> dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
            String address = input.getText().toString().trim();
            if (Discovery.parseManualAddress(address) == null) {
                Toast.makeText(this, "地址格式不正确", Toast.LENGTH_SHORT).show();
                return;
            }
            prefs.edit().putString("echo.scan.manualAddress", address).apply();
            dialog.dismiss();
            probeManualAddress(address);
        }));
        dialog.show();
    }

    private void probeManualAddress(String address) {
        if (discovering || scanning || saving) return;
        discovering = true;
        setDevicePill("正在连接…", Ui.ORANGE);
        statusTicker.setText("正在连接 " + address + "…");
        updateScanButton();
        updateControlsEnabled();
        io.execute(() -> {
            ScanModels.ScanDevice device = Discovery.probeHostname(address);
            main.post(() -> {
                if (isFinishing()) return;
                discovering = false;
                if (device == null) {
                    setDevicePill(devices.isEmpty() ? "未发现扫描仪" : "已发现 " + devices.size() + " 台扫描仪",
                            devices.isEmpty() ? Ui.ORANGE : Ui.GREEN);
                    statusTicker.setText("没有找到扫描服务：请检查地址与局域网连接");
                    updateScanButton();
                    updateControlsEnabled();
                    return;
                }
                int existing = -1;
                for (int i = 0; i < devices.size(); i++) {
                    if (devices.get(i).host.equals(device.host)) { existing = i; break; }
                }
                if (existing >= 0) devices.set(existing, device);
                else devices.add(device);
                int index = existing >= 0 ? existing : devices.size() - 1;
                selectedDevice = device;
                rebuildDeviceDropdown(index);
                prefs.edit().putString("echo.scan.deviceHost", device.host).apply();
                setDevicePill("已连接手动地址", Ui.GREEN);
                statusTicker.setText("准备就绪");
                updateScanButton();
                updateControlsEnabled();
            });
        });
    }

    // ------------------------------------------------------------ 扫描

    private void updateScanButton() {
        boolean enabled = !scanning && !saving && !discovering && selectedDevice != null;
        scanButton.setEnabled(enabled);
        scanButton.setAlpha(enabled ? 1f : 0.55f);
        if (scanning) scanButton.setText("正在扫描…");
        else if (saving) scanButton.setText("正在保存…");
        else scanButton.setText("开始扫描");
    }

    private void updateControlsEnabled() {
        boolean enabled = !scanning && !saving && !discovering;
        deviceDropdown.setEnabled(enabled && !scanning);
        paperDropdown.setEnabled(enabled);
        dpiDropdown.setEnabled(enabled);
        formatDropdown.setEnabled(enabled);
        sourceSeg.setEnabledState(enabled);
        colorSeg.setEnabledState(enabled);
        refreshButton.setEnabled(enabled);
        refreshButton.setAlpha(enabled ? 1f : 0.55f);
    }

    private void startScan() {
        if (scanning || saving || discovering) return;
        if (selectedDevice == null) {
            statusTicker.setText("请先选择扫描仪");
            return;
        }
        if (Build.VERSION.SDK_INT < 29 &&
                ContextCompat.checkSelfPermission(this, Manifest.permission.WRITE_EXTERNAL_STORAGE)
                        != PackageManager.PERMISSION_GRANTED) {
            ActivityCompat.requestPermissions(this,
                    new String[]{Manifest.permission.WRITE_EXTERNAL_STORAGE}, REQUEST_STORAGE);
            return;
        }
        final ScanModels.ScanDevice device = selectedDevice;
        final ScanModels.ScanOptions options = currentOptions();
        scanning = true;
        updateScanButton();
        updateControlsEnabled();
        statusTicker.setText("准备中…");
        io.execute(() -> {
            try {
                ScanModels.PendingScan result = ScannerService.scan(getApplicationContext(), device, options,
                        msg -> main.post(() -> { if (!isFinishing()) statusTicker.setText(msg); }));
                main.post(() -> { if (!isFinishing()) onScanFinished(result); });
            } catch (ScanModels.ScanException e) {
                String message = e.getMessage() == null ? "扫描失败" : e.getMessage();
                main.post(() -> { if (!isFinishing()) onScanFailed(message); });
            } catch (Throwable t) {
                String message = t.getMessage() == null ? t.getClass().getSimpleName() : t.getMessage();
                main.post(() -> { if (!isFinishing()) onScanFailed("扫描失败：" + message); });
            }
        });
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, @NonNull String[] permissions, @NonNull int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQUEST_STORAGE) {
            if (grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED) startScan();
            else Toast.makeText(this, "需要存储权限才能保存扫描件", Toast.LENGTH_SHORT).show();
        }
    }

    private void onScanFailed(String message) {
        scanning = false;
        updateScanButton();
        updateControlsEnabled();
        statusTicker.setText(message);
        new MaterialAlertDialogBuilder(this)
                .setTitle("扫描失败")
                .setMessage(message)
                .setPositiveButton("知道了", null)
                .show();
    }

    private void onScanFinished(ScanModels.PendingScan result) {
        scanning = false;
        pending = result;
        updateScanButton();
        updateControlsEnabled();
        if (!result.blackPages.isEmpty()) {
            statusTicker.setText("发现 " + result.blackPages.size() + " 页全黑无效帧，已自动跳过");
        } else {
            statusTicker.setText("扫描完成，请确认保存");
        }
        showSaveDialog(result);
    }

    private String previewFileNames(OutputSettings settings, ScanModels.PendingScan p, Date now) {
        int seq = settings.usesSequenceToken() ? OutputSettings.nextSequence(this, now) : 1;
        OutputSettings.NamingContext ctx = new OutputSettings.NamingContext(
                now, p.dpi, p.color, p.source, p.pageCount(), seq);
        String ext = "pdf".equals(p.format) ? "pdf" : ("jpg".equals(p.format) ? "jpg" : "png");
        List<String> bases = settings.baseNames(p.format, ctx);
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < bases.size(); i++) {
            if (i > 0) sb.append("、");
            sb.append(bases.get(i)).append('.').append(ext);
        }
        return sb.toString();
    }

    private void showSaveDialog(ScanModels.PendingScan p) {
        final OutputSettings settings = OutputSettings.load(this);
        final Date now = new Date();
        String folder = settings.destinationDisplay(now);
        String names = previewFileNames(settings, p, now);
        StringBuilder msg = new StringBuilder();
        msg.append("保存位置：").append(folder).append('\n');
        msg.append("文件名：").append(names).append('\n');
        msg.append(p.pageCount()).append(" 页 · ").append(p.dpi).append(" dpi · ")
                .append(OutputSettings.colorTitle(p.color)).append(" · ")
                .append(OutputSettings.sourceTitle(p.source));
        if (p.skippedBlack() > 0) {
            msg.append("\n已跳过 ").append(p.skippedBlack()).append(" 页全黑无效帧");
        }
        final boolean[] handled = {false};
        AlertDialog dialog = new MaterialAlertDialogBuilder(this)
                .setTitle("保存扫描件")
                .setMessage(msg.toString())
                .setPositiveButton("保存", (d, w) -> {
                    handled[0] = true;
                    commitPending(p, settings);
                })
                .setNegativeButton("取消", (d, w) -> {
                    handled[0] = true;
                    discardPending(p);
                })
                .setOnCancelListener(d -> {
                    if (!handled[0]) discardPending(p);
                })
                .create();
        dialog.show();
    }

    private void discardPending(ScanModels.PendingScan p) {
        ImagePipeline.removeStageDir(p.stageDir);
        if (pending == p) pending = null;
        statusTicker.setText("已取消保存，未写入任何文件");
        updateScanButton();
        updateControlsEnabled();
    }

    private void commitPending(ScanModels.PendingScan p, OutputSettings settings) {
        saving = true;
        updateScanButton();
        updateControlsEnabled();
        statusTicker.setText("正在保存到「文档/ECHO扫描」…");
        final Date saveDate = new Date();
        io.execute(() -> {
            try {
                List<ImagePipeline.Sink> files = ImagePipeline.commit(
                        getApplicationContext(), p, settings, saveDate);
                main.post(() -> {
                    if (isFinishing()) return;
                    saving = false;
                    pending = null;
                    HistoryStore.append(getApplicationContext(), files, p.pageCount(), p.format,
                            p.dpi, p.skippedBlack());
                    updateScanButton();
                    updateControlsEnabled();
                    onSaved(files);
                });
            } catch (Exception e) {
                String message = e.getMessage() == null ? "保存失败" : e.getMessage();
                main.post(() -> {
                    if (isFinishing()) return;
                    saving = false;
                    pending = null;
                    updateScanButton();
                    updateControlsEnabled();
                    statusTicker.setText(message);
                    new MaterialAlertDialogBuilder(MainActivity.this)
                            .setTitle("保存失败")
                            .setMessage(message)
                            .setPositiveButton("知道了", null)
                            .show();
                });
            }
        });
    }

    private void onSaved(List<ImagePipeline.Sink> files) {
        String folder = "文档/ECHO扫描";
        if (!files.isEmpty()) {
            String display = files.get(0).displayPath;
            int slash = display.lastIndexOf('/');
            if (slash > 0) folder = display.substring(0, slash);
        }
        statusTicker.setText("扫描完成 · 已保存 " + files.size() + " 个文件");
        StringBuilder msg = new StringBuilder();
        msg.append("保存位置：").append(folder).append('\n');
        for (int i = 0; i < files.size(); i++) {
            if (i > 0) msg.append('\n');
            msg.append(files.get(i).name);
        }
        new MaterialAlertDialogBuilder(this)
                .setTitle("保存成功")
                .setMessage(msg.toString())
                .setPositiveButton("完成", null)
                .setNegativeButton("扫描历史", (d, w) -> startActivity(new Intent(this, HistoryActivity.class)))
                .show();
    }
}
