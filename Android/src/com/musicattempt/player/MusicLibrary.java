package com.musicattempt.player;

import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.provider.OpenableColumns;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.UUID;

final class MusicLibrary {
    static final class Track {
        final String id, title, artist;

        Track(String id, String title, String artist) {
            this.id = id;
            this.title = title;
            this.artist = artist;
        }
    }

    static final class Module {
        final String name, link, provider;

        Module(String name, String link, String provider) {
            this.provider = provider;
            this.name = name;
            this.link = link;
        }
    }

    private static MusicLibrary instance;
    static synchronized MusicLibrary get(Context context) {
        if (instance == null) instance = new MusicLibrary(context.getApplicationContext());
        return instance;
    }

    private final Context context;
    private final SharedPreferences prefs;
    private final File directory;
    private String indexedTrackData;
    private final List<Track> indexedTracks = new ArrayList<>();
    private final Map<String, Track> tracksById = new HashMap<>();

    private MusicLibrary(Context context) {
        this.context = context;
        prefs = context.getSharedPreferences("library", Context.MODE_PRIVATE);
        directory = new File(context.getFilesDir(), "audio");
        File[] pending = directory.listFiles();
        if (pending != null) for (File file : pending) {
            String name = file.getName();
            if (name.startsWith("import-")) {
                file.delete();
            } else if (name.endsWith(".deleting")) {
                String id = name.substring(0, name.length() - ".deleting".length());
                JSONArray entries = array("tracks");
                boolean stillListed = false;
                for (int i = 0; i < entries.length(); i++) {
                    JSONObject entry = entries.optJSONObject(i);
                    if (entry != null && id.equals(entry.optString("id"))) { stillListed = true; break; }
                }
                if (stillListed) file.renameTo(file(id));
                else file.delete();
            }
        }
    }

    private JSONArray array(String key) {
        try { return new JSONArray(prefs.getString(key, "[]")); }
        catch (JSONException e) { return new JSONArray(); }
    }

    private JSONObject playlists() {
        try { return new JSONObject(prefs.getString("playlists", "{}")); }
        catch (JSONException e) { return new JSONObject(); }
    }

    File file(String id) { return new File(directory, id); }

    synchronized List<Track> tracks() {
        refreshTrackIndex();
        List<Track> result = new ArrayList<>();
        for (Track track : indexedTracks) if (file(track.id).isFile()) result.add(track);
        return result;
    }

    private void refreshTrackIndex() {
        String data = prefs.getString("tracks", "[]");
        if (data.equals(indexedTrackData)) return;
        indexedTracks.clear();
        tracksById.clear();
        JSONArray entries;
        try { entries = new JSONArray(data); }
        catch (JSONException e) { entries = new JSONArray(); }
        for (int i = 0; i < entries.length(); i++) {
            JSONObject item = entries.optJSONObject(i);
            if (item == null) continue;
            String id = item.optString("id");
            if (id.isEmpty()) continue;
            Track track = new Track(id, item.optString("title"), item.optString("artist"));
            indexedTracks.add(track);
            tracksById.putIfAbsent(id, track);
        }
        indexedTrackData = data;
    }

    synchronized Track track(String id) {
        refreshTrackIndex();
        return indexedTrack(id);
    }

    synchronized Track downloadedTrack(String title, String artist) {
        refreshTrackIndex();
        Track match = null;
        for (Track track : indexedTracks) {
            if (!track.title.trim().equalsIgnoreCase(title.trim())
                    || !track.artist.trim().equalsIgnoreCase(artist.trim()) || !file(track.id).isFile()) continue;
            if (match != null) return null;
            match = track;
        }
        return match;
    }

    synchronized void recordPlayback(String id) {
        JSONArray recent = array("recent");
        JSONArray updated = new JSONArray().put(id);
        for (int i = 0; i < recent.length() && updated.length() < 30; i++) {
            String previous = recent.optString(i);
            if (!previous.equals(id)) updated.put(previous);
        }
        prefs.edit().putString("recent", updated.toString()).apply();
    }

    synchronized List<Track> recommendations() {
        refreshTrackIndex();
        JSONArray history = array("recent");
        Map<String, Integer> recent = new HashMap<>();
        Map<String, Integer> artists = new HashMap<>();
        for (int i = 0; i < history.length(); i++) {
            Track track = indexedTrack(history.optString(i));
            if (track == null) continue;
            recent.put(track.id, i);
            String artist = track.artist.trim().toLowerCase(Locale.ROOT);
            if (!artist.isEmpty()) artists.merge(artist, history.length() - i, Integer::sum);
        }
        List<Track> result = new ArrayList<>();
        if (recent.isEmpty()) return result;
        result = tracks();
        result.sort((a, b) -> {
            boolean aRecent = recent.containsKey(a.id);
            boolean bRecent = recent.containsKey(b.id);
            if (aRecent != bRecent) return aRecent ? 1 : -1;
            if (aRecent) return Integer.compare(recent.get(b.id), recent.get(a.id));
            return Integer.compare(artists.getOrDefault(b.artist.trim().toLowerCase(Locale.ROOT), 0),
                    artists.getOrDefault(a.artist.trim().toLowerCase(Locale.ROOT), 0));
        });
        return new ArrayList<>(result.subList(0, Math.min(8, result.size())));
    }

    private Track indexedTrack(String id) {
        Track track = tracksById.get(id);
        return track != null && file(id).isFile() ? track : null;
    }

    synchronized List<Module> modules() {
        List<Module> result = new ArrayList<>();
        JSONArray entries = array("modules");
        for (int i = 0; i < entries.length(); i++) {
            JSONObject item = entries.optJSONObject(i);
            if (item != null) result.add(new Module(item.optString("name"), item.optString("link"), item.optString("provider")));
        }
        return result;
    }

    synchronized void installModule(URI link, ModuleCatalog catalog) throws IOException {
        registerModule(new Module(catalog.name, link.toString(), catalog.provider));
    }

    private void registerModule(Module module) throws IOException {
        List<Module> entries = modules();
        entries.removeIf(m -> m.link.equals(module.link));
        if (entries.size() >= 30) throw new IOException("Remove a module before installing another.");
        entries.add(module);
        saveModules(entries);
    }

    ModuleCatalog installModuleFile(Uri uri) throws IOException {
        byte[] bytes;
        try (InputStream input = context.getContentResolver().openInputStream(uri)) {
            if (input == null) throw new IOException("Couldn't read the selected module file.");
            bytes = readModuleBytes(input);
        }
        ModuleCatalog catalog = ModuleCatalog.parseModule(bytes, "");
        String identity = "local:" + digest(bytes);
        synchronized (this) {
            File file = localModuleFile(identity);
            File folder = file.getParentFile();
            if (!folder.isDirectory() && !folder.mkdirs()) throw new IOException("Couldn't create module storage.");
            boolean created = !file.isFile();
            if (created) {
                File pending = File.createTempFile("module-", ".tmp", folder);
                try {
                    try (FileOutputStream output = new FileOutputStream(pending)) { output.write(bytes); }
                    if (!pending.renameTo(file)) throw new IOException("Couldn't save the module file.");
                } finally { pending.delete(); }
            }
            try {
                registerModule(new Module(catalog.name, identity, catalog.provider));
            } catch (IOException error) {
                if (created) file.delete();
                throw error;
            }
        }
        return catalog;
    }

    byte[] moduleBytes(Module module) throws IOException {
        if (!module.link.startsWith("local:")) return ModuleCatalog.fetchBytes(ModuleCatalog.https(module.link));
        try (InputStream input = new FileInputStream(localModuleFile(module.link))) {
            return readModuleBytes(input);
        }
    }

    ModuleCatalog openModule(Module module) throws IOException {
        if (!module.provider.isEmpty()) return ModuleCatalog.eightSpine(module.provider);
        return ModuleCatalog.parseModule(moduleBytes(module), module.link);
    }

    private File localModuleFile(String identity) throws IOException {
        if (!identity.matches("local:[0-9a-f]{64}")) throw new IOException("Invalid local module.");
        return new File(new File(context.getFilesDir(), "modules"), identity.substring(6));
    }

    private static byte[] readModuleBytes(InputStream input) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        ModuleCatalog.copy(input, bytes, ModuleCatalog.MANIFEST_LIMIT);
        return bytes.toByteArray();
    }

    private static String digest(byte[] bytes) {
        try {
            StringBuilder value = new StringBuilder(64);
            for (byte b : MessageDigest.getInstance("SHA-256").digest(bytes)) {
                value.append(Character.forDigit((b >>> 4) & 15, 16)).append(Character.forDigit(b & 15, 16));
            }
            return value.toString();
        } catch (NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
    }

    synchronized void installEightSpineDirectory(List<Module> directory) throws IOException {
        List<Module> entries = modules();
        for (Module module : directory) {
            entries.removeIf(item -> item.link.equals(module.link) || item.link.equals(EightSpine.sourceLink(module.provider)));
            entries.add(module);
        }
        if (entries.size() > 30) throw new IOException("Remove a module before adding the 8Spine directory.");
        saveModules(entries);
    }

    synchronized void removeModule(String link) throws IOException {
        List<Module> entries = modules();
        entries.removeIf(m -> m.link.equals(link));
        saveModules(entries);
        if (link.startsWith("local:")) localModuleFile(link).delete();
    }

    private void saveModules(List<Module> entries) throws IOException {
        JSONArray value = new JSONArray();
        try {
            for (Module module : entries) value.put(new JSONObject().put("name", module.name).put("link", module.link).put("provider", module.provider));
        } catch (JSONException e) { throw new IOException(e); }
        if (!prefs.edit().putString("modules", value.toString()).commit()) throw new IOException("Couldn't save the module list.");
    }

    private interface AudioWriter { void write(FileOutputStream output) throws IOException; }

    Track importSong(ModuleCatalog.Song song) throws IOException {
        return importAudio(song.format, song.title, song.artist,
                output -> ModuleCatalog.download(song.url, output, ModuleCatalog.TRACK_LIMIT));
    }

    Track importFile(Uri uri) throws IOException {
        String fileName = "";
        try (Cursor cursor = context.getContentResolver().query(uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) fileName = cursor.getString(0);
        }
        if (fileName == null) fileName = "";
        String format = ModuleCatalog.formatForName(fileName);
        if (format.isEmpty()) {
            String mime = context.getContentResolver().getType(uri);
            if ("audio/mpeg".equals(mime)) format = "mp3";
            if ("audio/mp4".equals(mime) || "audio/x-m4a".equals(mime)) format = "m4a";
        }
        if (format.isEmpty()) throw new IOException("Choose an MP3 or M4A file.");
        int dot = fileName.lastIndexOf('.');
        String title = dot > 0 ? fileName.substring(0, dot) : fileName;
        return importAudio(format, title, "", output -> {
            try (InputStream input = context.getContentResolver().openInputStream(uri)) {
                if (input == null) throw new IOException("The selected file is unavailable.");
                ModuleCatalog.copy(input, output, ModuleCatalog.TRACK_LIMIT);
            }
        });
    }

    private Track importAudio(String format, String title, String artist, AudioWriter writer) throws IOException {
        if (!directory.isDirectory() && !directory.mkdirs() && !directory.isDirectory()) {
            throw new IOException("Couldn't create the music library.");
        }
        File staged = File.createTempFile("import-", ".part", directory);
        try {
            try (FileOutputStream output = new FileOutputStream(staged)) { writer.write(output); }
            MediaMetadataRetriever metadata = new MediaMetadataRetriever();
            try {
                metadata.setDataSource(staged.getAbsolutePath());
                if (!"yes".equals(metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO))) {
                    throw new IOException("The file does not contain playable audio.");
                }
                if (artist.isEmpty()) {
                    String tagged = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST);
                    if (tagged != null) artist = tagged;
                }
                if (title.isEmpty()) {
                    String tagged = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE);
                    title = tagged == null ? "Imported track" : tagged;
                }
            } catch (RuntimeException e) {
                throw new IOException("The file could not be opened as audio.", e);
            } finally {
                metadata.release();
            }
            byte[] header = new byte[12];
            try (InputStream input = new FileInputStream(staged)) {
                String detected = ModuleCatalog.sniffAudio(header, input.read(header));
                if (!detected.isEmpty()) format = detected;
            }
            if (format.isEmpty()) {
                throw new IOException("The module did not provide a supported direct audio file.");
            }
            String id = UUID.randomUUID() + "." + format;
            File destination = file(id);
            Track track = new Track(id, title, artist);
            synchronized (this) {
                JSONArray value = array("tracks");
                try { value.put(new JSONObject().put("id", id).put("title", title).put("artist", artist)); }
                catch (JSONException e) { throw new IOException(e); }
                if (!staged.renameTo(destination)) throw new IOException("Couldn't save the track.");
                if (!prefs.edit().putString("tracks", value.toString()).commit()) {
                    destination.delete();
                    throw new IOException("Couldn't update the library.");
                }
            }
            return track;
        } finally {
            staged.delete();
        }
    }

    synchronized List<String> playlistNames() {
        Iterator<String> keys = playlists().keys();
        List<String> names = new ArrayList<>();
        while (keys.hasNext()) names.add(keys.next());
        names.sort(String.CASE_INSENSITIVE_ORDER);
        return names;
    }

    synchronized List<Track> playlist(String name) {
        refreshTrackIndex();
        List<Track> result = new ArrayList<>();
        JSONArray ids = playlists().optJSONArray(name);
        if (ids != null) for (int i = 0; i < ids.length(); i++) {
            Track track = indexedTrack(ids.optString(i));
            if (track != null) result.add(track);
        }
        return result;
    }

    synchronized void createPlaylist(String name) throws IOException {
        JSONObject value = playlists();
        if (name.isEmpty()) throw new IOException("Enter a playlist name.");
        if (value.has(name)) throw new IOException("That playlist already exists.");
        writePlaylist(value, name, new JSONArray());
    }

    synchronized void addToPlaylist(String name, String id) throws IOException {
        JSONObject value = playlists();
        JSONArray ids = value.optJSONArray(name);
        if (ids == null) throw new IOException("The playlist was removed.");
        for (int i = 0; i < ids.length(); i++) if (id.equals(ids.optString(i))) return;
        writePlaylist(value, name, ids.put(id));
    }

    synchronized void removeFromPlaylist(String name, String id) throws IOException {
        JSONObject value = playlists();
        JSONArray ids = value.optJSONArray(name);
        if (ids == null) return;
        JSONArray remaining = new JSONArray();
        for (int i = 0; i < ids.length(); i++) if (!id.equals(ids.optString(i))) remaining.put(ids.optString(i));
        writePlaylist(value, name, remaining);
    }

    synchronized void deleteTrack(String id) throws IOException {
        File audio = file(id);
        File staged = new File(directory, id + ".deleting");
        if (!audio.isFile()) return;
        if (!audio.renameTo(staged)) throw new IOException("Couldn't remove the audio file.");

        JSONArray entries = array("tracks");
        JSONArray remaining = new JSONArray();
        for (int i = 0; i < entries.length(); i++) {
            JSONObject item = entries.optJSONObject(i);
            if (item != null && !id.equals(item.optString("id"))) remaining.put(item);
        }
        JSONObject lists = playlists();
        try {
            Iterator<String> names = lists.keys();
            while (names.hasNext()) {
                String name = names.next();
                JSONArray tracks = lists.getJSONArray(name);
                JSONArray kept = new JSONArray();
                for (int i = 0; i < tracks.length(); i++) if (!id.equals(tracks.optString(i))) kept.put(tracks.optString(i));
                lists.put(name, kept);
            }
            if (!prefs.edit().putString("tracks", remaining.toString()).putString("playlists", lists.toString()).commit()) {
                throw new IOException("Couldn't update the library.");
            }
        } catch (JSONException | IOException e) {
            staged.renameTo(audio);
            throw new IOException("Couldn't update the library.", e);
        }
        staged.delete();
    }

    private void writePlaylist(JSONObject value, String name, JSONArray ids) throws IOException {
        try { value.put(name, ids); }
        catch (JSONException e) { throw new IOException(e); }
        if (!prefs.edit().putString("playlists", value.toString()).commit()) throw new IOException("Couldn't save the playlist.");
    }
}
