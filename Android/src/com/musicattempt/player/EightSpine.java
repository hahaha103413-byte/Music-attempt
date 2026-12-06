package com.musicattempt.player;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.net.URI;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Base64;
import java.util.List;
import java.util.regex.Pattern;

final class EightSpine {
    static final String CERBERUS = "cerberus";
    static final String QOBUZ = "qobuz";
    private static final String QOBUZ_API = "https://qobuz.squid.wtf/api";
    private static final String[] TIDAL_API = {"https://tidal.squid.wtf", "https://triton.squid.wtf"};

    static String sourceLink(String provider) {
        return "https://raw.githubusercontent.com/Jawsh777/8spine-modules/99dda6b2a57e6c076705802b2d595f97b05dbe0f/dist/" + provider + ".8spine";
    }

    private EightSpine() {}

    static boolean isDirectory(URI link) {
        return "8spine-modules.pages.dev".equalsIgnoreCase(link.getHost()) &&
                ("/".equals(link.getPath()) || "".equals(link.getPath()) || "/module-source.json".equals(link.getPath()) ||
                "/dist/module-source.json".equals(link.getPath()));
    }

    static String providerFromSource(String text) {
        if (text.startsWith("export const CERBERUS_MODULE_CODE = `") && declaresId(text, CERBERUS)) return CERBERUS;
        if (text.startsWith("export const QOBUZ_MODULE_CODE = `") && declaresId(text, QOBUZ)) return QOBUZ;
        return "";
    }

    private static boolean declaresId(String text, String id) {
        return Pattern.compile("\\bid\\s*:\\s*['\"]" + id + "['\"]").matcher(text).find();
    }

    static String name(String provider) {
        if (CERBERUS.equals(provider)) return "Cerberus";
        if (QOBUZ.equals(provider)) return "Qobuz (Squid.wtf)";
        throw new IllegalArgumentException("Unknown 8Spine provider");
    }

    static List<ModuleCatalog.Song> search(String provider, String query) throws IOException {
        String encoded = URLEncoder.encode(query, "UTF-8");
        return readSearch(provider, QOBUZ.equals(provider)
                ? request(QOBUZ_API + "/get-music?q=" + encoded + "&offset=0")
                : tidal("/search/?s=" + encoded + "&limit=25"));
    }

    static List<ModuleCatalog.Song> readSearch(String provider, JSONObject response) throws IOException {
        List<ModuleCatalog.Song> songs = new ArrayList<>();
        try {
            JSONObject data = response.getJSONObject("data");
            JSONArray items = QOBUZ.equals(provider) ? data.getJSONObject("tracks").getJSONArray("items") : data.getJSONArray("items");
            for (int i = 0; i < Math.min(50, items.length()); i++) {
                JSONObject item = items.optJSONObject(i);
                if (item == null) continue;
                String id = item.optString("id", "");
                String title = item.optString("title", "").trim();
                if (!id.matches("[0-9]{1,20}") || title.isEmpty()) continue;
                JSONObject artist = item.optJSONObject(QOBUZ.equals(provider) ? "performer" : "artist");
                JSONArray artists = item.optJSONArray("artists");
                if (artist == null && artists != null) artist = artists.optJSONObject(0);
                songs.add(new ModuleCatalog.Song(title, artist == null ? "" : artist.optString("name"), "", null, provider, id));
            }
        } catch (JSONException e) {
            throw new IOException("The provider returned an unexpected search response.", e);
        }
        return songs;
    }

    static ModuleCatalog.Song resolve(ModuleCatalog.Song song) throws IOException {
        JSONObject data = QOBUZ.equals(song.provider) ? request(QOBUZ_API + "/download-music?track_id=" + song.remoteId + "&quality=5")
                : tidal("/track/?id=" + song.remoteId + "&quality=HIGH");
        return readStream(song, data);
    }

    static ModuleCatalog.Song readStream(ModuleCatalog.Song song, JSONObject response) throws IOException {
        try {
            JSONObject data = response.getJSONObject("data");
            if (QOBUZ.equals(song.provider)) {
                if (!response.optBoolean("success")) throw new IOException("The provider did not supply a download.");
                return new ModuleCatalog.Song(song.title, song.artist, "mp3", ModuleCatalog.https(data.getString("url")));
            }
            byte[] bytes = Base64.getDecoder().decode(data.getString("manifest"));
            JSONObject manifest = new JSONObject(new String(bytes, StandardCharsets.UTF_8));
            if (!"NONE".equalsIgnoreCase(manifest.optString("encryptionType", "NONE")) ||
                    !"audio/mp4".equalsIgnoreCase(manifest.optString("mimeType"))) {
                throw new IOException("The provider did not supply an unprotected M4A file.");
            }
            return new ModuleCatalog.Song(song.title, song.artist, "m4a", ModuleCatalog.https(manifest.getJSONArray("urls").getString(0)));
        } catch (JSONException | IllegalArgumentException e) {
            throw new IOException("The provider did not supply a direct audio file.", e);
        }
    }

    private static JSONObject tidal(String path) throws IOException {
        IOException failure = null;
        for (String endpoint : TIDAL_API) {
            try { return request(endpoint + path); }
            catch (IOException e) { failure = e; }
        }
        throw new IOException("Cerberus is unavailable.", failure);
    }

    private static JSONObject request(String link) throws IOException {
        try {
            return new JSONObject(ModuleCatalog.fetchText(ModuleCatalog.https(link)));
        } catch (JSONException e) {
            throw new IOException("The provider returned invalid data.", e);
        }
    }
}
