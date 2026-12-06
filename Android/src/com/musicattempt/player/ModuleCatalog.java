package com.musicattempt.player;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import javax.net.ssl.HttpsURLConnection;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

final class ModuleCatalog {
    static final long TRACK_LIMIT = 100L * 1024 * 1024;
    static final long MANIFEST_LIMIT = 512L * 1024;

    static final class Song {
        final String title, artist, format, provider, remoteId;
        final URI url;

        Song(String title, String artist, String format, URI url) {
            this(title, artist, format, url, "", "");
        }

        Song(String title, String artist, String format, URI url, String provider, String remoteId) {
            this.provider = provider;
            this.remoteId = remoteId;
            this.title = title;
            this.artist = artist;
            this.format = format;
            this.url = url;
        }
    }

    final String name;
    final List<Song> songs;
    final String provider;

    private ModuleCatalog(String name, List<Song> songs) {
        this(name, songs, "");
    }

    private ModuleCatalog(String name, List<Song> songs, String provider) {
        this.provider = provider;
        this.name = name;
        this.songs = Collections.unmodifiableList(songs);
    }

    static URI https(String value) throws IOException {
        try {
            URI uri = new URI(value.trim());
            if (value.length() <= 4096 && "https".equalsIgnoreCase(uri.getScheme()) &&
                    uri.getHost() != null && uri.getRawUserInfo() == null && uri.getRawFragment() == null) {
                return uri;
            }
        } catch (URISyntaxException ignored) {
            // Report URL configuration errors consistently.
        }
        throw new IOException("Enter a valid HTTPS link.");
    }

    static String formatForName(String value) {
        int dot = value.lastIndexOf('.');
        String format = dot < 0 ? "" : value.substring(dot + 1).toLowerCase(Locale.ROOT);
        return FORMATS.contains(format) ? format : "";
    }

    private static final List<String> FORMATS = java.util.Arrays.asList("mp3", "m4a", "aac", "flac", "wav", "ogg");

    static String audioFormat(String file, String hint) {
        String format = formatForName(file);
        if (!format.isEmpty()) return format;
        String normalized = hint.split(";", 2)[0].trim().toLowerCase(Locale.ROOT);
        if (FORMATS.contains(normalized)) return normalized;
        switch (normalized) {
            case "audio/mpeg": return "mp3";
            case "audio/mp4": case "audio/x-m4a": return "m4a";
            case "audio/aac": return "aac";
            case "audio/flac": case "audio/x-flac": return "flac";
            case "audio/wav": case "audio/x-wav": return "wav";
            case "audio/ogg": return "ogg";
            default: return "";
        }
    }

    static String sniffAudio(byte[] header, int count) {
        if (count < 4) return "";
        String marker = new String(header, 0, Math.min(12, count), StandardCharsets.ISO_8859_1);
        if (marker.startsWith("ID3")) return "mp3";
        if (marker.startsWith("fLaC")) return "flac";
        if (marker.startsWith("OggS")) return "ogg";
        if (marker.startsWith("RIFF") && marker.endsWith("WAVE")) return "wav";
        if (count >= 8 && marker.substring(4, 8).equals("ftyp")) return "m4a";
        if ((header[0] & 255) == 255 && (header[1] & 224) == 224) {
            return (header[1] & 246) == 240 ? "aac" : "mp3";
        }
        return "";
    }

    static ModuleCatalog parse(String text) throws IOException {
        try {
            JSONObject root = new JSONObject(text);
            Object version = root.get("version");
            String name = requiredText(root, "name", 80);
            JSONArray entries = root.getJSONArray("tracks");
            if (!(version instanceof Number) || ((Number) version).doubleValue() != 1 || entries.length() > 1000) {
                throw new IOException("Use a version 1 catalog with at most 1,000 tracks.");
            }
            List<Song> songs = new ArrayList<>();
            for (int i = 0; i < entries.length(); i++) {
                JSONObject entry = entries.getJSONObject(i);
                String title = requiredText(entry, "title", 200);
                String artist = entry.isNull("artist") ? "" : requiredString(entry, "artist", 200);
                URI url = https(requiredText(entry, "url", 4096));
                String format = entry.isNull("format") ? formatForName(url.getPath())
                        : requiredText(entry, "format", 3).toLowerCase(Locale.ROOT);
                if (!"mp3".equals(format) && !"m4a".equals(format)) {
                    throw new IOException("Track " + (i + 1) + " must specify an MP3 or M4A file.");
                }
                songs.add(new Song(title, artist, format, url));
            }
            return new ModuleCatalog(name, songs);
        } catch (JSONException e) {
            throw new IOException("The link must return a valid music module JSON catalog.", e);
        }
    }

    private static String requiredString(JSONObject object, String key, int limit) throws JSONException {
        Object value = object.get(key);
        if (!(value instanceof String) || ((String) value).length() > limit) throw new JSONException(key);
        return ((String) value).trim();
    }

    private static String requiredText(JSONObject object, String key, int limit) throws JSONException {
        String value = requiredString(object, key, limit);
        if (value.isEmpty()) throw new JSONException(key);
        return value;
    }

    static ModuleCatalog eightSpine(String provider) {
        return new ModuleCatalog(EightSpine.name(provider), Collections.emptyList(), provider);
    }

    static ModuleCatalog fetch(URI link) throws IOException {
        return parseModule(fetchBytes(link), link.getPath());
    }

    static ModuleCatalog parseModule(byte[] bytes, String fileName) throws IOException {
        if (bytes.length == 0 || bytes.length > MANIFEST_LIMIT) throw new IOException("The module file is empty or too large.");
        String text = new String(bytes, StandardCharsets.UTF_8).trim();
        if (text.startsWith("\uFEFF")) text = text.substring(1).trim();
        String provider = EightSpine.providerFromSource(text);
        if (!provider.isEmpty()) return new ModuleCatalog(EightSpine.moduleName(text, provider), Collections.emptyList(), provider);
        if (fileName.toLowerCase(Locale.ROOT).endsWith(".8spine") || text.startsWith("export ")) {
            throw new IOException("This file is not a recognized 8Spine template-export module.");
        }
        return parse(text);
    }

    static String fetchText(URI link) throws IOException {
        return new String(fetchBytes(link), StandardCharsets.UTF_8);
    }

    static byte[] fetchBytes(URI link) throws IOException {
        ByteArrayOutputStream buffer = new ByteArrayOutputStream();
        download(link, buffer, MANIFEST_LIMIT);
        return buffer.toByteArray();
    }

    static URI download(URI uri, OutputStream destination, long limit) throws IOException {
        URI current = https(uri.toString());
        for (int redirects = 0; redirects <= 5; redirects++) {
            URL url = current.toURL();
            HttpsURLConnection connection = (HttpsURLConnection) url.openConnection();
            connection.setInstanceFollowRedirects(false);
            connection.setConnectTimeout(15000);
            connection.setReadTimeout(30000);
            try {
                int status = connection.getResponseCode();
                if (status == 301 || status == 302 || status == 303 || status == 307 || status == 308) {
                    String target = connection.getHeaderField("Location");
                    if (target == null) throw new IOException("The server returned an incomplete redirect.");
                    try {
                        current = https(current.resolve(target).toString());
                    } catch (IllegalArgumentException e) {
                        throw new IOException("Invalid download redirect.", e);
                    }
                    continue;
                }
                if (status != 200) throw new IOException("The server returned HTTP " + status + ".");
                if (connection.getContentLengthLong() > limit) throw new IOException("The download exceeds the size limit.");
                try (InputStream stream = connection.getInputStream()) {
                    copy(stream, destination, limit);
                }
                return current;
            } finally {
                connection.disconnect();
            }
        }
        throw new IOException("The server redirected too many times.");
    }

    static void copy(InputStream stream, OutputStream destination, long limit) throws IOException {
        byte[] buffer = new byte[32768];
        long total = 0;
        for (int read; (read = stream.read(buffer)) != -1;) {
            if (Thread.currentThread().isInterrupted()) throw new IOException("Download cancelled.");
            total += read;
            if (total > limit) throw new IOException("The file exceeds the size limit.");
            destination.write(buffer, 0, read);
        }
        if (total == 0) throw new IOException("The file is empty.");
    }
}
