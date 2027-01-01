package com.echoes9.echoscan;

import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** 兼容任意命名空间前缀的轻量 XML 提取工具。 */
final class XmlUtil {
    private XmlUtil() {}

    static String firstTag(String xml, String tag) {
        if (xml == null) return null;
        String t = Pattern.quote(tag);
        Pattern p = Pattern.compile("<(?:[A-Za-z0-9_]+:)?" + t + "(?:\\s[^>]*)?>([^<]*)</(?:[A-Za-z0-9_]+:)?" + t + ">");
        Matcher m = p.matcher(xml);
        if (!m.find()) return null;
        return m.group(1).trim();
    }

    static String block(String xml, String tag) {
        if (xml == null) return null;
        String t = Pattern.quote(tag);
        Pattern p = Pattern.compile("<(?:[A-Za-z0-9_]+:)?" + t + "(?:\\s[^>]*)?>([\\s\\S]*?)</(?:[A-Za-z0-9_]+:)?" + t + ">");
        Matcher m = p.matcher(xml);
        if (!m.find()) return null;
        return m.group(1);
    }

    static List<String> allValues(String xml, String tag) {
        List<String> out = new ArrayList<>();
        if (xml == null) return out;
        String t = Pattern.quote(tag);
        Pattern p = Pattern.compile("<(?:[A-Za-z0-9_]+:)?" + t + "(?:\\s[^>]*)?>([^<]*)</(?:[A-Za-z0-9_]+:)?" + t + ">");
        Matcher m = p.matcher(xml);
        while (m.find()) out.add(m.group(1).trim());
        return out;
    }

    static String escape(String text) {
        if (text == null) return "";
        return text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;");
    }

    static String faultText(String xml) {
        if (xml == null) return "";
        String code = firstTag(xml, "Value");
        if (code == null) code = "";
        String reason = firstTag(xml, "Text");
        if (reason == null) reason = firstTag(xml, "faultstring");
        if (reason == null) reason = "";
        String combined = (code + " " + reason).trim();
        if (!combined.isEmpty()) return combined;
        return xml.length() > 300 ? xml.substring(0, 300) : xml;
    }

    static String faultText(byte[] data) {
        if (data == null || data.length == 0) return "";
        return faultText(new String(data, java.nio.charset.StandardCharsets.UTF_8));
    }
}
