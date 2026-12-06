package com.musicattempt.player;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

final class EightSpine {
    static final String CERBERUS = "cerberus";
    static final String QOBUZ = "qobuz";
    static final String TORBOX = "torbox";
    static final String SCRIPT = "8spine-script";
    static final String[] DIRECTORY = {CERBERUS, QOBUZ, TORBOX};

    static String sourceLink(String provider) {
        return "https://raw.githubusercontent.com/Jawsh777/8spine-modules/99dda6b2a57e6c076705802b2d595f97b05dbe0f/dist/" + provider + ".8spine";
    }

    private EightSpine() {}

    static boolean isDirectory(URI link) {
        return "8spine-modules.pages.dev".equalsIgnoreCase(link.getHost()) &&
                ("/".equals(link.getPath()) || "".equals(link.getPath()) || "/module-source.json".equals(link.getPath()) ||
                "/dist/module-source.json".equals(link.getPath()));
    }

    static List<MusicLibrary.Module> directoryEntries(URI link) {
        String[] paths = {"/module-source.json", "/dist/module-source.json"};
        if (link.getPath().endsWith("module-source.json")) paths = new String[]{link.toString()};
        for (String path : paths) {
            URI index = link.resolve(path);
            try {
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                URI resolvedIndex = ModuleCatalog.download(index, bytes, ModuleCatalog.MANIFEST_LIMIT);
                List<MusicLibrary.Module> entries = parseDirectory(resolvedIndex, new String(bytes.toByteArray(), StandardCharsets.UTF_8));
                if (!entries.isEmpty()) return entries;
            } catch (IOException | JSONException ignored) {
                // Use the public snapshot if the directory is unavailable.
            }
        }
        List<MusicLibrary.Module> entries = new ArrayList<>();
        for (String provider : DIRECTORY) {
            entries.add(new MusicLibrary.Module(name(provider), sourceLink(provider), provider));
        }
        return entries;
    }

    static List<MusicLibrary.Module> parseDirectory(URI index, String content) throws JSONException {
        JSONObject root = new JSONObject(content);
        Map<String, MusicLibrary.Module> entries = new LinkedHashMap<>();
        for (Iterator<String> keys = root.keys(); keys.hasNext();) {
            String key = keys.next();
            JSONArray group = root.optJSONArray(key);
            if (!key.startsWith("category:") || group == null) continue;
            for (int i = 0; i < group.length(); i++) {
                JSONObject entry = group.optJSONObject(i);
                if (entry == null || !"MODULE".equalsIgnoreCase(entry.optString("type", "MODULE"))) continue;
                String title = entry.optString("name").trim();
                String path = entry.optString("download", entry.optString("file"));
                if (title.isEmpty() || title.length() > 80 || path.isEmpty()) continue;
                try {
                    URI source = ModuleCatalog.https(index.resolve(path).toString());
                    if (!source.getPath().toLowerCase(Locale.ROOT).endsWith(".8spine")) continue;
                    String id = entry.optString("id");
                    String provider = CERBERUS.equals(id) || QOBUZ.equals(id) ? id
                            : ("music-torrent-search".equals(id) ? TORBOX : SCRIPT);
                    entries.put(source.toString(), new MusicLibrary.Module(title, source.toString(), provider));
                } catch (IllegalArgumentException | IOException ignored) {
                    // Invalid entries do not block the rest of the index.
                }
            }
        }
        return new ArrayList<>(entries.values());
    }

    static String providerFromSource(String text) {
        if (!text.matches("(?s)^export\\s+const\\s+[\\w$]+\\s*=\\s*`.+`\\s*;?\\s*$")) return "";
        if (declaresId(text, CERBERUS)) return CERBERUS;
        if (declaresId(text, QOBUZ)) return QOBUZ;
        if (declaresId(text, "music-torrent-search")) return TORBOX;
        return SCRIPT;
    }

    private static boolean declaresId(String text, String id) {
        return Pattern.compile("\\bid\\s*:\\s*['\"]" + id + "['\"]").matcher(text).find();
    }

    static String name(String provider) {
        if (CERBERUS.equals(provider)) return "Cerberus";
        if (QOBUZ.equals(provider)) return "Qobuz (Squid.wtf)";
        if (TORBOX.equals(provider)) return "Torrentio Music (TorBox)";
        return "8Spine module";
    }

    static String moduleName(String source, String provider) {
        if (!SCRIPT.equals(provider)) return name(provider);
        java.util.regex.Matcher title = Pattern.compile("(?m)^\\s*name\\s*:\\s*['\"]([^'\"\\r\\n]{1,80})['\"]").matcher(source);
        return title.find() ? title.group(1).trim() : name(provider);
    }
}
