package com.echoes9.echoscan;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.UUID;

/** 扫描历史：只保存记录（最多 30 条），不复制文件。 */
final class HistoryStore {
    private static final String KEY = "echo.scan.history.v1";
    private static final int MAX_ENTRIES = 30;

    static final class Entry {
        String id;
        long time;
        List<String> uris = new ArrayList<>();
        List<String> names = new ArrayList<>();
        int pages;
        String format;
        int dpi;
        int skippedBlack;

        String summary() {
            StringBuilder sb = new StringBuilder();
            sb.append(pages).append(" 页 · ").append(formatName())
                    .append(" · ").append(dpi).append(" dpi");
            if (names.size() > 1) sb.append(" · ").append(names.size()).append(" 个文件");
            if (skippedBlack > 0) sb.append(" · ").append(skippedBlack).append(" 页未扫到");
            return sb.toString();
        }

        String formatName() {
            if ("pdf".equalsIgnoreCase(format)) return "PDF";
            if ("png".equalsIgnoreCase(format)) return "PNG";
            return "JPEG";
        }

        String dateText() {
            return OutputSettings.formatDate(new java.util.Date(time), "yyyy-MM-dd HH:mm");
        }

        String firstName() {
            return names.isEmpty() ? "（无文件）" : names.get(0);
        }
    }

    static List<Entry> load(Context ctx) {
        SharedPreferences p = OutputSettings.prefs(ctx);
        String raw = p.getString(KEY, null);
        List<Entry> list = new ArrayList<>();
        if (raw == null || raw.isEmpty()) return list;
        try {
            JSONArray arr = new JSONArray(raw);
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.getJSONObject(i);
                Entry e = new Entry();
                e.id = o.optString("id", UUID.randomUUID().toString());
                e.time = o.optLong("time", 0);
                JSONArray uris = o.optJSONArray("uris");
                JSONArray names = o.optJSONArray("names");
                if (uris != null) for (int j = 0; j < uris.length(); j++) e.uris.add(uris.optString(j));
                if (names != null) for (int j = 0; j < names.length(); j++) e.names.add(names.optString(j));
                e.pages = o.optInt("pages", 0);
                e.format = o.optString("format", "pdf");
                e.dpi = o.optInt("dpi", 300);
                e.skippedBlack = o.optInt("skippedBlack", 0);
                list.add(e);
            }
        } catch (Exception ignored) {
        }
        Collections.sort(list, (a, b) -> Long.compare(b.time, a.time));
        return list;
    }

    static void append(Context ctx, List<ImagePipeline.Sink> files, int pages, String format,
                       int dpi, int skippedBlack) {
        if (files == null || files.isEmpty()) return;
        List<Entry> list = load(ctx);
        Entry e = new Entry();
        e.id = UUID.randomUUID().toString();
        e.time = System.currentTimeMillis();
        for (ImagePipeline.Sink f : files) {
            e.uris.add(f.uri);
            e.names.add(f.name);
        }
        e.pages = pages;
        e.format = format;
        e.dpi = dpi;
        e.skippedBlack = skippedBlack;
        list.add(0, e);
        while (list.size() > MAX_ENTRIES) list.remove(list.size() - 1);
        save(ctx, list);
    }

    static void clear(Context ctx) {
        OutputSettings.prefs(ctx).edit().remove(KEY).apply();
    }

    private static void save(Context ctx, List<Entry> list) {
        JSONArray arr = new JSONArray();
        try {
            for (Entry e : list) {
                JSONObject o = new JSONObject();
                o.put("id", e.id);
                o.put("time", e.time);
                o.put("uris", new JSONArray(e.uris));
                o.put("names", new JSONArray(e.names));
                o.put("pages", e.pages);
                o.put("format", e.format);
                o.put("dpi", e.dpi);
                o.put("skippedBlack", e.skippedBlack);
                arr.put(o);
            }
        } catch (Exception ignored) {
        }
        OutputSettings.prefs(ctx).edit().putString(KEY, arr.toString()).apply();
    }
}
