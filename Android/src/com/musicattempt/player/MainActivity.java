package com.musicattempt.player;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ComponentName;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.text.Editable;
import android.text.TextWatcher;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.widget.Button;
import android.widget.ArrayAdapter;
import android.widget.Spinner;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MainActivity extends Activity {
    private static final int BACKGROUND = Color.rgb(16, 24, 21);
    private static final int SURFACE = Color.rgb(28, 42, 35);
    private static final int ACCENT = Color.rgb(136, 226, 175);
    private static final int TEXT = Color.rgb(241, 248, 244);
    private static final int MUTED = Color.rgb(166, 187, 176);
    private static final int FILES_REQUEST = 10;
    private static final int MODULE_FILE_REQUEST = 11;
    private static final int SAVE_MODULE_REQUEST = 12;

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final Handler main = new Handler(Looper.getMainLooper());
    private MusicLibrary library;
    private LinearLayout root, body, playerBar;
    private TextView status, nowPlaying;
    private Button playPause;
    private SeekBar seek;
    private PlaybackService playback;
    private boolean bound, seeking, busy;
    private String screen = "Library";
    private String openedPlaylist, openedModule;
    private static final int CATALOG_PAGE_SIZE = 60;
    private boolean sorted;
    private String pendingModuleExport;

    private final ServiceConnection connection = new ServiceConnection() {
        @Override public void onServiceConnected(ComponentName name, IBinder service) {
            playback = ((PlaybackService.Connection)service).player();
            updatePlayer();
        }
        @Override public void onServiceDisconnected(ComponentName name) {
            playback = null;
            updatePlayer();
        }
    };

    private final Runnable refreshPlayer = new Runnable() {
        @Override public void run() {
            updatePlayer();
            main.postDelayed(this, 400);
        }
    };

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        library = MusicLibrary.get(this);
        pendingModuleExport = saved == null ? null : saved.getString("moduleExport");
        root = column();
        root.setBackgroundColor(BACKGROUND);
        if (Build.VERSION.SDK_INT >= 30) {
            getWindow().setDecorFitsSystemWindows(false);
            root.setOnApplyWindowInsetsListener((view, insets) -> {
                android.view.WindowInsetsController systemBars = view.getWindowInsetsController();
                if (systemBars != null) systemBars.setSystemBarsAppearance(0,
                        android.view.WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS |
                        android.view.WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS);
                android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
                view.setPadding(bars.left, bars.top, bars.right, bars.bottom);
                return insets;
            });
        }
        setContentView(root);

        LinearLayout heading = row();
        heading.setPadding(dp(18), dp(12), dp(14), dp(8));
        TextView name = text("Music-attempt", 27, TEXT, true);
        heading.addView(name, weighted());
        heading.addView(button("＋ Add music", this::chooseSource, true));
        root.addView(heading);

        status = text("", 13, ACCENT, false);
        status.setPadding(dp(18), 0, dp(18), dp(8));
        status.setVisibility(View.GONE);
        root.addView(status);

        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        body = column();
        body.setPadding(dp(18), dp(8), dp(18), dp(16));
        scroll.addView(body);
        root.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1));

        createPlayerBar();
        LinearLayout tabs = row();
        tabs.setBackgroundColor(SURFACE);
        tabs.setPadding(dp(8), dp(5), dp(8), dp(5));
        for (String tab : new String[]{"Library", "Playlists", "Modules"}) {
            tabs.addView(button(tab, () -> navigate(tab), false), weighted());
        }
        root.addView(tabs);
        navigate("Library");
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putString("moduleExport", pendingModuleExport);
    }

    @Override protected void onStart() {
        super.onStart();
        bound = bindService(new Intent(this, PlaybackService.class), connection, BIND_AUTO_CREATE);
        main.post(refreshPlayer);
    }

    @Override protected void onStop() {
        main.removeCallbacks(refreshPlayer);
        if (bound) unbindService(connection);
        bound = false;
        playback = null;
        super.onStop();
    }

    @Override protected void onDestroy() {
        worker.shutdown();
        super.onDestroy();
    }

    @Override public void onBackPressed() {
        if (openedPlaylist != null || openedModule != null || !"Library".equals(screen)) navigate("Library");
        else super.onBackPressed();
    }

    private void navigate(String target) {
        screen = target;
        openedPlaylist = null;
        openedModule = null;
        if ("Modules".equals(target)) showModules();
        else if ("Playlists".equals(target)) showPlaylists();
        else showLibrary();
    }

    private void resetBody(String title, String description) {
        body.removeAllViews();
        TextView heading = text(title, 32, TEXT, true);
        if (Build.VERSION.SDK_INT >= 28) heading.setAccessibilityHeading(true);
        body.addView(heading);
        if (description != null) body.addView(text(description, 14, MUTED, false));
    }

    private void showLibrary() {
        List<MusicLibrary.Track> tracks = library.tracks();
        resetBody("Library", tracks.size() + (tracks.size() == 1 ? " track" : " tracks") + " available offline");
        LinearLayout listening = row();
        listening.addView(button("For You", this::showRecommendations, false), weighted());
        listening.addView(button("Equalizer", this::showEqualizer, false), weighted());
        addSpaced(body, listening);
        if (tracks.isEmpty()) {
            LinearLayout empty = column();
            empty.setPadding(dp(18), dp(18), dp(18), dp(18));
            empty.setBackground(shape(SURFACE, 18));
            empty.addView(text("Add your first track", 20, TEXT, true));
            empty.addView(text("Import MP3 or M4A files, or install a module link to browse its catalog.", 15, MUTED, false));
            empty.addView(button("Add music", this::chooseSource, true));
            addSpaced(body, empty);
            return;
        }
        LinearLayout actions = row();
        actions.addView(button("Shuffle", () -> play(tracks, 0, true), true), weighted());
        actions.addView(button(sorted ? "Sorted by title" : "Sort by title", () -> { sorted = !sorted; showLibrary(); }, false), weighted());
        addSpaced(body, actions);
        if (sorted) tracks.sort((a, b) -> String.CASE_INSENSITIVE_ORDER.compare(a.title, b.title));
        showTrackRows(tracks, null);
    }

    private void showRecommendations() {
        screen = "For You";
        List<MusicLibrary.Track> tracks = library.recommendations();
        resetBody("For You", tracks.isEmpty() ? "Play a downloaded track to get recommendations." : "From your library, based on what you play.");
        addSpaced(body, button("‹ Library", () -> navigate("Library"), false));
        showTrackRows(tracks, null);
    }

    private void showEqualizer() {
        new AlertDialog.Builder(this).setTitle("Equalizer")
                .setSingleChoiceItems(PlaybackService.EQUALIZER_PRESETS, PlaybackService.equalizerPreset(this), (dialog, preset) -> {
                    PlaybackService.saveEqualizerPreset(this, preset);
                    if (playback != null && !playback.applyEqualizer()) toast("Equalizer is unavailable on this audio output.");
                    dialog.dismiss();
                })
                .setNegativeButton("Cancel", null).show();
    }

    private void showTrackRows(List<MusicLibrary.Track> tracks, String playlist) {
        for (int i = 0; i < tracks.size(); i++) {
            MusicLibrary.Track track = tracks.get(i);
            int index = i;
            LinearLayout line = row();
            TextView icon = text("♪", 21, ACCENT, true);
            icon.setGravity(Gravity.CENTER);
            icon.setBackground(shape(SURFACE, 9));
            line.addView(icon, new LinearLayout.LayoutParams(dp(42), dp(42)));
            LinearLayout labels = column();
            labels.setPadding(dp(12), dp(8), dp(6), dp(8));
            labels.setBackground(ripple(Color.TRANSPARENT, 8));
            labels.addView(text(track.title, 16, TEXT, true));
            if (!track.artist.isEmpty()) labels.addView(text(track.artist, 13, MUTED, false));
            labels.setOnClickListener(view -> play(tracks, index, false));
            line.addView(labels, weighted());
            Button more = button("⋯", () -> trackActions(track, playlist), false);
            more.setContentDescription("Options for " + track.title);
            line.addView(more);
            addSpaced(body, line);
        }
    }

    private void chooseSource() {
        new AlertDialog.Builder(this).setTitle("Music sources")
                .setItems(new String[]{"Files", "Installed modules", "Add Module Link", "Import Module File"}, (dialog, item) -> {
                    if (item == 0) chooseFiles();
                    else if (item == 1) navigate("Modules");
                    else if (item == 2) promptForModule();
                    else chooseModuleFile();
                }).setNegativeButton("Cancel", null).show();
    }

    private void chooseFiles() {
        Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                .setType("audio/*").putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
        try { startActivityForResult(picker, FILES_REQUEST); }
        catch (android.content.ActivityNotFoundException error) { showError("No Files picker is available on this device."); }
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == SAVE_MODULE_REQUEST) {
            saveModuleDocument(result == RESULT_OK && data != null ? data.getData() : null);
            return;
        }
        if (request == MODULE_FILE_REQUEST && result == RESULT_OK && data != null && data.getData() != null) {
            Uri uri = data.getData();
            runWork("Checking module file…", () -> library.installModuleFile(uri), catalog -> {
                navigate("Modules");
                toast(catalog.name + " installed.");
            });
            return;
        }
        if (request != FILES_REQUEST || result != RESULT_OK || data == null) return;
        ArrayList<Uri> uris = new ArrayList<>();
        ClipData collection = data.getClipData();
        if (collection != null) {
            for (int i = 0; i < collection.getItemCount(); i++) {
                Uri uri = collection.getItemAt(i).getUri();
                if (uri != null) uris.add(uri);
            }
        } else if (data.getData() != null) uris.add(data.getData());
        if (uris.isEmpty()) return;
        runWork("Importing files…", () -> {
            int imported = 0;
            String firstFailure = null;
            for (Uri uri : uris) {
                try { library.importFile(uri); imported++; }
                catch (IOException | RuntimeException error) {
                    if (firstFailure == null) firstFailure = errorMessage(error);
                }
            }
            if (imported == 0) throw new IOException(firstFailure);
            return imported + " added, " + (uris.size() - imported) + " skipped.";
        }, message -> { navigate("Library"); toast(message); });
    }

    private void showModules() {
        List<MusicLibrary.Module> modules = library.modules();
        resetBody("Modules", "Add a module link or import a saved module file.");
        addSpaced(body, button("＋ Add Module Link", this::promptForModule, true));
        addSpaced(body, button("Import Module File", this::chooseModuleFile, false));
        if (modules.isEmpty()) addSpaced(body, text("No modules installed yet.", 15, MUTED, false));
        for (MusicLibrary.Module module : modules) {
            LinearLayout line = row();
            line.addView(button(module.name, () -> openModule(module), false), weighted());
            Button remove = button("⋯", () -> moduleOptions(module), false);
            remove.setContentDescription("Options for " + module.name);
            line.addView(remove);
            addSpaced(body, line);
        }
    }

    private void promptForModule() {
        EditText field = new EditText(this);
        field.setSingleLine(true);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        field.setHint("https://example.com/module.8spine");
        new AlertDialog.Builder(this).setTitle("Add Module Link").setView(field)
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Install", (dialog, item) -> runWork("Checking module…", () -> {
                    URI link = ModuleCatalog.https(field.getText().toString());
                    if (EightSpine.isDirectory(link)) {
                        List<MusicLibrary.Module> directory = EightSpine.directoryEntries(link);
                        library.installEightSpineDirectory(directory);
                        return directory.size() + " 8Spine modules";
                    }
                    ModuleCatalog catalog = ModuleCatalog.fetch(link);
                    library.installModule(link, catalog);
                    return catalog.name;
                }, name -> { navigate("Modules"); toast(name + " installed."); })).show();
    }

    private void chooseModuleFile() {
        Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("*/*");
        try { startActivityForResult(picker, MODULE_FILE_REQUEST); }
        catch (android.content.ActivityNotFoundException error) { showError("No Files picker is available on this device."); }
    }

    private void moduleOptions(MusicLibrary.Module module) {
        new AlertDialog.Builder(this).setTitle(module.name)
                .setItems(new String[]{"Save Module File", "Remove module"}, (dialog, item) -> {
                    if (item == 0) exportModule(module);
                    else confirmRemove(module);
                }).setNegativeButton("Cancel", null).show();
    }

    private void exportModule(MusicLibrary.Module module) {
        runWork("Preparing module file…", () -> {
            byte[] bytes = library.moduleBytes(module);
            ModuleCatalog catalog = ModuleCatalog.parseModule(bytes, module.link);
            String extension = catalog.provider.isEmpty() ? ".json" : ".8spine";
            File staged = File.createTempFile("module-export-", extension, getCacheDir());
            try (FileOutputStream output = new FileOutputStream(staged)) { output.write(bytes); }
            return staged;
        }, staged -> {
            pendingModuleExport = staged.getName();
            String extension = staged.getName().endsWith(".json") ? ".json" : ".8spine";
            String name = module.name.replaceAll("[^a-zA-Z0-9 _.-]", "_").trim();
            Intent picker = new Intent(Intent.ACTION_CREATE_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(extension.equals(".json") ? "application/json" : "application/octet-stream")
                    .putExtra(Intent.EXTRA_TITLE, (name.isEmpty() ? "music-module" : name) + extension);
            try { startActivityForResult(picker, SAVE_MODULE_REQUEST); }
            catch (android.content.ActivityNotFoundException error) {
                pendingModuleExport = null;
                staged.delete();
                showError("No Files picker is available on this device.");
            }
        });
    }

    private void saveModuleDocument(Uri destination) {
        String name = pendingModuleExport;
        pendingModuleExport = null;
        if (name == null || !name.matches("module-export-[0-9]+\\.(json|8spine)")) return;
        File staged = new File(getCacheDir(), name);
        if (destination == null) { staged.delete(); return; }
        runWork("Saving module file…", () -> {
            try (FileInputStream input = new FileInputStream(staged);
                 OutputStream output = getContentResolver().openOutputStream(destination, "wt")) {
                if (output == null) throw new IOException("Couldn't open the destination document.");
                ModuleCatalog.copy(input, output, ModuleCatalog.MANIFEST_LIMIT);
            } finally { staged.delete(); }
            return true;
        }, saved -> toast("Module file saved."));
    }

    private void confirmRemove(MusicLibrary.Module module) {
        new AlertDialog.Builder(this).setTitle("Remove " + module.name + "?")
                .setMessage("Downloaded tracks stay in your library.")
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Remove", (dialog, which) -> write(() -> library.removeModule(module.link), () -> navigate("Modules")))
                .show();
    }

    private void openModule(MusicLibrary.Module module) {
        if (!module.provider.isEmpty()) {
            openSpineModule(module);
            return;
        }
        runWork("Loading " + module.name + "…", () -> library.openModule(module), catalog -> {
            if (!"Modules".equals(screen)) return;
            openedModule = module.link;
            resetBody(catalog.name, "Tap a track to import and play it offline.");
            addSpaced(body, button("‹ Modules", () -> navigate("Modules"), false));
            EditText search = new EditText(this);
            search.setSingleLine(true);
            search.setHint("Search title or artist");
            addSpaced(body, search);
            LinearLayout results = column();
            body.addView(results);
            renderSongs(catalog.songs, "", results, CATALOG_PAGE_SIZE);
            search.addTextChangedListener(new TextWatcher() {
                @Override public void beforeTextChanged(CharSequence value, int start, int count, int after) {}
                @Override public void onTextChanged(CharSequence value, int start, int before, int count) {
                    renderSongs(catalog.songs, value.toString().trim().toLowerCase(Locale.ROOT), results, CATALOG_PAGE_SIZE);
                }
                @Override public void afterTextChanged(Editable value) {}
            });
        });
    }

    private void openSpineModule(MusicLibrary.Module module) {
        runWork("Opening " + module.name + "…", () -> {
            String source = new String(library.moduleBytes(module), StandardCharsets.UTF_8);
            JSONObject info = (JSONObject) SpineRuntime.run(this, source, "inspect", null, new JSONObject());
            return new SpineCatalog(source, info);
        }, catalog -> {
            if (!"Modules".equals(screen)) return;
            openedModule = module.link;
            String title = catalog.info.optString("name", module.name);
            resetBody(title, "Search the module or set up its provider account.");
            addSpaced(body, button("‹ Modules", () -> navigate("Modules"), false));
            EditText search = new EditText(this);
            search.setSingleLine(true);
            search.setHint("Search title or artist");
            addSpaced(body, search);

            LinearLayout actions = row();
            LinearLayout results = column();
            actions.addView(button("Search online", () -> {
                String query = search.getText().toString().trim();
                if (query.isEmpty()) { toast("Enter a title or artist."); return; }
                loadSpineResults(module, catalog, "search", query, results);
            }, true), weighted());
            JSONArray settings = catalog.info.optJSONArray("settings");
            if (settings != null && settings.length() > 0) {
                actions.addView(button("Settings", () -> editSpineSettings(settings, catalog.values), false), weighted());
            }
            if (catalog.info.optBoolean("cloud")) {
                actions.addView(button("Cloud library", () -> loadSpineResults(module, catalog, "cloud", null, results), false), weighted());
            }
            addSpaced(body, actions);
            body.addView(results);
        });
    }

    private static final class SpineCatalog {
        final String source;
        final JSONObject info;
        final JSONObject values = new JSONObject();
        SpineCatalog(String source, JSONObject info) { this.source = source; this.info = info; }
    }

    private void editSpineSettings(JSONArray settings, JSONObject values) {
        if (busy) { toast("Wait for the module to finish its current operation."); return; }
        ScrollView scroll = new ScrollView(this);
        LinearLayout form = column();
        form.setPadding(dp(20), 0, dp(20), 0);
        scroll.addView(form);
        Map<String, EditText> fields = new LinkedHashMap<>();
        Map<String, Spinner> selectors = new LinkedHashMap<>();
        Map<String, List<String>> choices = new LinkedHashMap<>();
        for (int i = 0; i < settings.length(); i++) {
            JSONObject option = settings.optJSONObject(i);
            if (option == null) continue;
            String key = option.optString("key");
            String type = option.optString("type");
            String label = option.optString("label", key);
            String current = values.optString(key, option.optString("defaultValue"));
            form.addView(text(label, 16, TEXT, true));
            String description = option.optString("description");
            if (!description.isEmpty()) form.addView(text(description, 13, MUTED, false));
            JSONArray items = option.optJSONArray("options");

            if ("selector".equals(type) && items != null && items.length() > 0) {
                List<String> labels = new ArrayList<>();
                List<String> keys = new ArrayList<>();
                for (int j = 0; j < items.length(); j++) {
                    JSONObject item = items.optJSONObject(j);
                    if (item == null) continue;
                    keys.add(item.optString("value"));
                    labels.add(item.optString("label", item.optString("value")));
                }
                if (keys.isEmpty()) continue;
                Spinner spinner = new Spinner(this);
                spinner.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_spinner_dropdown_item, labels));
                spinner.setSelection(Math.max(0, keys.indexOf(current)));
                spinner.setContentDescription(label);
                selectors.put(key, spinner);
                choices.put(key, keys);
                form.addView(spinner);
            } else if ("text".equals(type) || "password".equals(type) || "debrid".equals(type)) {
                EditText field = new EditText(this);
                field.setSingleLine(true);
                field.setContentDescription(label);
                field.setText(current);
                String lower = (key + " " + label).toLowerCase(Locale.ROOT);
                if ("password".equals(type) || "debrid".equals(type) || lower.contains("key") || lower.contains("token")) {
                    field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
                }
                fields.put(key, field);
                form.addView(field);
            }
        }
        new AlertDialog.Builder(this).setTitle("Module settings").setView(scroll)
                .setMessage("Values apply to this open module. Account keys are shared with its code for provider requests.")
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Apply", (dialog, option) -> {
                    try {
                        for (Map.Entry<String, EditText> entry : fields.entrySet())
                            values.put(entry.getKey(), entry.getValue().getText().toString().trim());
                        for (Map.Entry<String, Spinner> entry : selectors.entrySet())
                            values.put(entry.getKey(), choices.get(entry.getKey()).get(entry.getValue().getSelectedItemPosition()));
                    } catch (JSONException e) { showError("Couldn't apply module settings."); }
                }).show();
    }

    private void loadSpineResults(MusicLibrary.Module module, SpineCatalog catalog, String action,
                                  String argument, LinearLayout results) {
        runWork("Loading module results…",
                () -> (JSONArray) SpineRuntime.run(this, catalog.source, action, argument, catalog.values),
                list -> {
                    if (!module.link.equals(openedModule)) return;
                    results.removeAllViews();
                    if (list.length() == 0) addSpaced(results, text("No results.", 15, MUTED, false));
                    for (int i = 0; i < list.length(); i++) {
                        JSONObject item = list.optJSONObject(i);
                        if (item == null) continue;
                        String title = item.optString("title");
                        String artist = item.optString("artist");
                        String kind = item.optString("kind");
                        String label = artist.isEmpty() ? title : title + " · " + artist;
                        addSpaced(results, button(label, () -> {
                            if ("album".equals(kind)) {
                                loadSpineResults(module, catalog, "files", item.optString("id"), results);
                            } else if (!playDownloadedTrack(title, artist)) {
                                runWork("Resolving " + title + "…", () -> {
                                    JSONObject resolved = (JSONObject) SpineRuntime.run(this, catalog.source, "resolve", item, catalog.values);
                                    URI url = ModuleCatalog.https(resolved.optString("url"));
                                    String format = ModuleCatalog.audioFormat(url.getPath(), resolved.optString("format"));
                                    return library.importSong(new ModuleCatalog.Song(title, artist, format, url));
                                }, track -> toast(track.title + " added to Library."));
                            }
                        }, false));
                    }
                });
    }

    private void renderSongs(List<ModuleCatalog.Song> songs, String query, LinearLayout results, int limit) {
        results.removeAllViews();
        int matches = 0;
        for (ModuleCatalog.Song song : songs) {
            if (!song.title.toLowerCase(Locale.ROOT).contains(query) && !song.artist.toLowerCase(Locale.ROOT).contains(query)) continue;
            if (++matches > limit) break;
            LinearLayout line = row();
            LinearLayout labels = column();
            labels.setPadding(0, dp(6), dp(8), dp(6));
            labels.addView(text(song.title, 16, TEXT, true));
            if (!song.artist.isEmpty()) labels.addView(text(song.artist, 13, MUTED, false));
            line.addView(labels, weighted());
            boolean downloaded = library.downloadedTrack(song.title, song.artist) != null;
            Button get = button(downloaded ? "▶ Play" : "↓ Import", () -> {
                if (!playDownloadedTrack(song.title, song.artist)) {
                    runWork("Downloading " + song.title + "…", () -> library.importSong(song), track -> {
                        toast(track.title + " added to Library.");
                        renderSongs(songs, query, results, limit);
                    });
                }
            }, false);
            get.setContentDescription((downloaded ? "Play " : "Import ") + song.title);
            line.addView(get);
            addSpaced(results, line);
        }
        if (matches == 0) addSpaced(results, text("No matching tracks.", 15, MUTED, false));
        if (matches > limit) addSpaced(results, button("Show more", () ->
                renderSongs(songs, query, results, limit + CATALOG_PAGE_SIZE), false));
    }

    private void showPlaylists() {
        resetBody("Playlists", "Group the tracks in your offline library.");
        addSpaced(body, button("＋ New playlist", this::createPlaylist, true));
        for (String name : library.playlistNames()) {
            addSpaced(body, button(name + "  ›", () -> openPlaylist(name), false));
        }
    }

    private void createPlaylist() {
        EditText field = new EditText(this);
        field.setSingleLine(true);
        field.setHint("Playlist name");
        new AlertDialog.Builder(this).setTitle("New playlist").setView(field)
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Create", (dialog, item) -> {
                    String name = field.getText().toString().trim();
                    write(() -> library.createPlaylist(name), () -> openPlaylist(name));
                }).show();
    }

    private void openPlaylist(String name) {
        openedPlaylist = name;
        List<MusicLibrary.Track> tracks = library.playlist(name);
        resetBody(name, tracks.size() + (tracks.size() == 1 ? " track" : " tracks"));
        addSpaced(body, button("‹ Playlists", () -> navigate("Playlists"), false));
        if (tracks.isEmpty()) {
            addSpaced(body, text("Use a track’s options in Library to add it here.", 15, MUTED, false));
            return;
        }
        LinearLayout actions = row();
        actions.addView(button("Play", () -> play(tracks, 0, false), true), weighted());
        actions.addView(button("Shuffle", () -> play(tracks, 0, true), false), weighted());
        addSpaced(body, actions);
        showTrackRows(tracks, name);
    }

    private void trackActions(MusicLibrary.Track track, String playlist) {
        if (playlist != null) {
            new AlertDialog.Builder(this).setTitle(track.title).setItems(new String[]{"Remove from playlist"},
                    (dialog, item) -> write(() -> library.removeFromPlaylist(playlist, track.id), () -> openPlaylist(playlist)))
                    .setNegativeButton("Cancel", null).show();
            return;
        }
        new AlertDialog.Builder(this).setTitle(track.title)
                .setItems(new String[]{"Add to playlist", "Delete download"}, (dialog, item) -> {
                    if (item == 0) addToPlaylist(track);
                    else confirmDelete(track);
                }).setNegativeButton("Cancel", null).show();
    }

    private void addToPlaylist(MusicLibrary.Track track) {
        List<String> names = library.playlistNames();
        if (names.isEmpty()) { toast("Create a playlist in the Playlists tab first."); return; }
        new AlertDialog.Builder(this).setTitle("Add to playlist")
                .setItems(names.toArray(new String[0]), (dialog, item) ->
                        write(() -> library.addToPlaylist(names.get(item), track.id), () -> toast("Added to " + names.get(item))))
                .setNegativeButton("Cancel", null).show();
    }

    private void confirmDelete(MusicLibrary.Track track) {
        new AlertDialog.Builder(this).setTitle("Delete " + track.title + "?")
                .setMessage("This removes the download from your library and playlists.")
                .setNegativeButton("Cancel", null)
                .setPositiveButton("Delete", (dialog, item) -> write(() -> library.deleteTrack(track.id), () -> {
                    if (playback != null) playback.removeTrack(track.id);
                    navigate("Library");
                })).show();
    }

    private boolean playDownloadedTrack(String title, String artist) {
        MusicLibrary.Track track = library.downloadedTrack(title, artist);
        if (track == null) return false;
        play(Collections.singletonList(track), 0, false);
        return true;
    }

    private void play(List<MusicLibrary.Track> tracks, int index, boolean shuffle) {
        if (tracks.isEmpty()) return;
        ArrayList<String> ids = new ArrayList<>();
        for (MusicLibrary.Track track : tracks) ids.add(track.id);
        if (shuffle) Collections.shuffle(ids);
        Intent start = new Intent(this, PlaybackService.class).setAction(PlaybackService.START)
                .putStringArrayListExtra("queue", ids).putExtra("index", index);
        startForegroundService(start);
    }

    private void createPlayerBar() {
        playerBar = column();
        playerBar.setPadding(dp(14), dp(4), dp(8), dp(4));
        playerBar.setBackgroundColor(SURFACE);
        LinearLayout buttons = row();
        nowPlaying = text("", 14, TEXT, true);
        nowPlaying.setMaxLines(2);
        buttons.addView(nowPlaying, weighted());
        Button previous = button("⏮", () -> { if (playback != null) playback.previous(); }, false);
        previous.setContentDescription("Previous track");
        buttons.addView(previous);
        playPause = button("▶", () -> { if (playback != null) { playback.toggle(); updatePlayer(); } }, true);
        buttons.addView(playPause);
        Button next = button("⏭", () -> { if (playback != null) playback.next(); }, false);
        next.setContentDescription("Next track");
        buttons.addView(next);
        playerBar.addView(buttons);
        seek = new SeekBar(this);
        seek.setContentDescription("Playback position");
        seek.setProgressTintList(ColorStateList.valueOf(ACCENT));
        seek.setThumbTintList(ColorStateList.valueOf(ACCENT));
        seek.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onProgressChanged(SeekBar bar, int progress, boolean user) {}
            @Override public void onStartTrackingTouch(SeekBar bar) { seeking = true; }
            @Override public void onStopTrackingTouch(SeekBar bar) {
                if (playback != null) playback.seek(bar.getProgress());
                seeking = false;
            }
        });
        playerBar.addView(seek);
        playerBar.setVisibility(View.GONE);
        root.addView(playerBar);
    }

    private void updatePlayer() {
        MusicLibrary.Track track = playback == null ? null : playback.track();
        playerBar.setVisibility(track == null ? View.GONE : View.VISIBLE);
        if (playback == null) return;
        String error = playback.takeError();
        if (error != null) toast(error);
        if (track == null) return;
        String label = track.artist.isEmpty() ? track.title : track.title + "\n" + track.artist;
        if (!android.text.TextUtils.equals(nowPlaying.getText(), label)) nowPlaying.setText(label);
        boolean playing = playback.isPlaying();
        String symbol = playing ? "Ⅱ" : "▶";
        if (!android.text.TextUtils.equals(playPause.getText(), symbol)) playPause.setText(symbol);
        String action = playing ? "Pause" : "Play";
        if (!android.text.TextUtils.equals(playPause.getContentDescription(), action)) playPause.setContentDescription(action);
        if (!seeking) {
            int duration = playback.duration();
            seek.setMax(Math.max(1, duration));
            seek.setEnabled(duration > 0);
            seek.setProgress(playback.position());
        }
    }

    private interface Work<T> { T run() throws IOException; }
    private interface Action { void run() throws IOException; }
    private interface Result<T> { void accept(T value); }

    private void write(Action action, Runnable success) {
        runWork("Updating library…", () -> { action.run(); return true; }, result -> success.run());
    }

    private <T> void runWork(String message, Work<T> action, Result<T> success) {
        if (busy) { toast("Please wait for the current operation."); return; }
        busy = true;
        status.setText(message);
        status.setVisibility(View.VISIBLE);
        worker.execute(() -> {
            try {
                T value = action.run();
                runOnUiThread(() -> { if (finishWork()) success.accept(value); });
            } catch (IOException | RuntimeException error) {
                runOnUiThread(() -> { if (finishWork()) showError(errorMessage(error)); });
            }
        });
    }

    private boolean finishWork() {
        if (isDestroyed() || isFinishing()) return false;
        busy = false;
        status.setVisibility(View.GONE);
        return true;
    }

    private static String errorMessage(Exception error) {
        return error.getLocalizedMessage() == null ? "Try again with a valid file or module link." : error.getLocalizedMessage();
    }

    private void showError(String message) {
        if (!isFinishing()) new AlertDialog.Builder(this).setTitle("Couldn't complete the request")
                .setMessage(message).setPositiveButton("OK", null).show();
    }

    private void toast(String value) { Toast.makeText(this, value, Toast.LENGTH_SHORT).show(); }
    private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }
    private LinearLayout column() { LinearLayout layout = new LinearLayout(this); layout.setOrientation(LinearLayout.VERTICAL); return layout; }
    private LinearLayout row() { LinearLayout layout = new LinearLayout(this); layout.setGravity(Gravity.CENTER_VERTICAL); return layout; }
    private LinearLayout.LayoutParams weighted() { return new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1); }
    private void addSpaced(LinearLayout parent, View child) {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        params.topMargin = dp(8);
        parent.addView(child, params);
    }

    private TextView text(String value, int size, int color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(value);
        view.setTextSize(size);
        view.setTextColor(color);
        if (bold) view.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        return view;
    }

    private Button button(String value, Runnable action, boolean primary) {
        Button button = new Button(this);
        button.setAllCaps(false);
        button.setText(value);
        button.setTextSize(14);
        button.setTextColor(primary ? BACKGROUND : TEXT);
        button.setBackground(ripple(primary ? ACCENT : SURFACE, 12));
        button.setMinimumWidth(0);
        button.setMinWidth(0);
        button.setMinHeight(dp(44));
        button.setPadding(dp(9), dp(8), dp(9), dp(8));
        button.setOnClickListener(view -> action.run());
        return button;
    }

    private GradientDrawable shape(int color, int radius) {
        GradientDrawable shape = new GradientDrawable();
        shape.setColor(color);
        shape.setCornerRadius(dp(radius));
        return shape;
    }

    private RippleDrawable ripple(int color, int radius) {
        return new RippleDrawable(ColorStateList.valueOf(0x3388e2af), shape(color, radius), shape(Color.WHITE, radius));
    }
}
