package com.musicattempt.player;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.MediaPlayer;
import android.media.audiofx.Equalizer;
import android.content.Context;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.os.Binder;
import android.os.IBinder;

import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

public final class PlaybackService extends Service {
    static final String START = "com.musicattempt.player.START";
    static final String TOGGLE = "com.musicattempt.player.TOGGLE";
    static final String NEXT = "com.musicattempt.player.NEXT";
    static final String PREVIOUS = "com.musicattempt.player.PREVIOUS";
    private static final String CHANNEL = "offline_playback";
    private static final int NOTIFICATION = 1;

    final class Connection extends Binder {
        PlaybackService player() { return PlaybackService.this; }
    }

    private final Connection binder = new Connection();
    private final List<String> queue = new ArrayList<>();
    private MediaSession session;
    private MediaPlayer player;
    private Equalizer equalizer;
    private boolean recordedPlayback;
    static final String[] EQUALIZER_PRESETS = {"Off", "Bass Boost", "Vocal", "Treble Boost"};
    private static final String EQUALIZER_PREFS = "playback_settings";

    static int equalizerPreset(Context context) {
        int value = context.getSharedPreferences(EQUALIZER_PREFS, MODE_PRIVATE).getInt("equalizer", 0);
        return value >= 0 && value < EQUALIZER_PRESETS.length ? value : 0;
    }

    static void saveEqualizerPreset(Context context, int preset) {
        context.getSharedPreferences(EQUALIZER_PREFS, MODE_PRIVATE).edit().putInt("equalizer", preset).apply();
    }

    boolean applyEqualizer() {
        if (player == null || !prepared) return true;
        int preset = equalizerPreset(this);
        try {
            if (preset == 0) {
                if (equalizer != null) equalizer.setEnabled(false);
                return true;
            }
            if (equalizer == null) equalizer = new Equalizer(0, player.getAudioSessionId());
            short[] range = equalizer.getBandLevelRange();
            for (short band = 0; band < equalizer.getNumberOfBands(); band++) {
                int frequency = equalizer.getCenterFreq(band) / 1000;
                int gain = 0;
                if (preset == 1 && frequency <= 250) gain = 400;
                else if (preset == 2 && frequency >= 500 && frequency <= 4000) gain = 300;
                else if (preset == 3 && frequency >= 3500) gain = 400;
                equalizer.setBandLevel(band, (short)Math.max(range[0], Math.min(range[1], gain)));
            }
            return equalizer.setEnabled(true) == android.media.audiofx.AudioEffect.SUCCESS;
        } catch (RuntimeException unsupported) {
            return false;
        }
    }
    private AudioManager audio;
    private AudioFocusRequest focus;
    private boolean prepared, wantsPlayback, foreground, audioFocused;
    private int index;
    private MusicLibrary.Track track;
    private String error;

    @Override public void onCreate() {
        super.onCreate();
        getSystemService(NotificationManager.class).createNotificationChannel(
                new NotificationChannel(CHANNEL, "Offline playback", NotificationManager.IMPORTANCE_LOW));
        audio = getSystemService(AudioManager.class);
        AudioAttributes attributes = attributes();
        focus = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(attributes)
                .setOnAudioFocusChangeListener(change -> {
                    if (change == AudioManager.AUDIOFOCUS_LOSS ||
                            change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT ||
                            change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK) pause();
                }).build();
        session = new MediaSession(this, "Music-attempt");
        session.setCallback(new MediaSession.Callback() {
            @Override public void onPlay() { resume(); }
            @Override public void onPause() { pause(); }
            @Override public void onSkipToNext() { next(); }
            @Override public void onSkipToPrevious() { previous(); }
            @Override public void onSeekTo(long position) { seek((int) Math.max(0, Math.min(Integer.MAX_VALUE, position))); }
            @Override public void onStop() { finishQueue(); }
        });
    }

    @Override public IBinder onBind(Intent intent) { return binder; }

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null) return START_NOT_STICKY;
        String action = intent.getAction();
        if (START.equals(action)) {
            ArrayList<String> ids = intent.getStringArrayListExtra("queue");
            if (ids == null || ids.isEmpty()) {
                stopSelf();
                return START_NOT_STICKY;
            }
            queue.clear();
            queue.addAll(ids);
            index = Math.max(0, Math.min(queue.size() - 1, intent.getIntExtra("index", 0)));
            error = null;
            load();
        } else if (TOGGLE.equals(action)) toggle();
        else if (NEXT.equals(action)) next();
        else if (PREVIOUS.equals(action)) previous();
        return START_NOT_STICKY;
    }

    private static AudioAttributes attributes() {
        return new AudioAttributes.Builder().setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .setUsage(AudioAttributes.USAGE_MEDIA).build();
    }

    private void load() {
        releasePlayer();
        track = MusicLibrary.get(this).track(queue.get(index));
        if (track == null) {
            fail("This track is no longer in the library.");
            return;
        }
        wantsPlayback = true;
        session.setActive(true);
        session.setMetadata(new MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, track.title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, track.artist).build());
        if (!foreground) {
            startForeground(NOTIFICATION, notification());
            foreground = true;
        }

        player = new MediaPlayer();
        recordedPlayback = false;
        player.setAudioAttributes(attributes());
        player.setOnPreparedListener(ready -> {
            if (ready != player) return;
            prepared = true;
            if (!applyEqualizer()) error = "Equalizer is unavailable on this audio output.";
            session.setMetadata(new MediaMetadata.Builder()
                    .putString(MediaMetadata.METADATA_KEY_TITLE, track.title)
                    .putString(MediaMetadata.METADATA_KEY_ARTIST, track.artist)
                    .putLong(MediaMetadata.METADATA_KEY_DURATION, ready.getDuration()).build());
            if (wantsPlayback) resume();
            else updateState();
        });
        player.setOnCompletionListener(complete -> {
            if (complete != player) return;
            if (index + 1 < queue.size()) { index++; load(); }
            else finishQueue();
        });
        player.setOnErrorListener((failed, code, extra) -> {
            if (failed == player) fail("This track could not be played.");
            return true;
        });
        try {
            player.setDataSource(MusicLibrary.get(this).file(track.id).getAbsolutePath());
            player.prepareAsync();
            updateState();
        } catch (IOException | RuntimeException e) {
            fail("This track could not be opened.");
        }
    }

    private void fail(String message) {
        error = message;
        finishQueue();
    }

    private void finishQueue() {
        wantsPlayback = false;
        releasePlayer();
        track = null;
        queue.clear();
        abandonFocus();
        session.setActive(false);
        if (foreground) stopForeground(STOP_FOREGROUND_REMOVE);
        foreground = false;
        stopSelf();
    }

    private void releasePlayer() {
        prepared = false;
        if (equalizer != null) {
            equalizer.release();
            equalizer = null;
        }
        if (player != null) player.release();
        player = null;
    }

    private void abandonFocus() {
        if (audioFocused) audio.abandonAudioFocusRequest(focus);
        audioFocused = false;
    }

    private void resume() {
        if (player == null) return;
        wantsPlayback = true;
        if (!prepared) return;
        if (!audioFocused) audioFocused = audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
        if (audioFocused) {
            player.start();
            if (!recordedPlayback && track != null) {
                MusicLibrary.get(this).recordPlayback(track.id);
                recordedPlayback = true;
            }
        }
        else {
            wantsPlayback = false;
            error = "Android did not grant audio focus.";
        }
        updateState();
    }

    private void pause() {
        wantsPlayback = false;
        if (isPlaying()) player.pause();
        abandonFocus();
        updateState();
    }

    void toggle() {
        if (wantsPlayback) pause();
        else resume();
    }

    void next() {
        if (track != null && index + 1 < queue.size()) { index++; load(); }
    }

    void previous() {
        if (track == null) return;
        if (position() > 3000 || index == 0) seek(0);
        else { index--; load(); }
    }

    void seek(int time) {
        if (prepared) {
            player.seekTo(Math.max(0, Math.min(duration(), time)));
            updateState();
        }
    }

    void removeTrack(String id) {
        int removed = queue.indexOf(id);
        if (removed < 0) return;
        if (removed == index) {
            finishQueue();
            return;
        }
        queue.remove(removed);
        if (removed < index) index--;
    }

    MusicLibrary.Track track() { return track; }
    boolean isPlaying() { return prepared && player.isPlaying(); }
    int duration() { return prepared ? player.getDuration() : 0; }
    int position() { return prepared ? player.getCurrentPosition() : 0; }
    String takeError() { String result = error; error = null; return result; }

    private void updateState() {
        int state = player == null ? PlaybackState.STATE_STOPPED :
                !prepared && wantsPlayback ? PlaybackState.STATE_BUFFERING :
                isPlaying() ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED;
        session.setPlaybackState(new PlaybackState.Builder()
                .setState(state, position(), isPlaying() ? 1 : 0)
                .setActions(PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE |
                        PlaybackState.ACTION_SEEK_TO | PlaybackState.ACTION_SKIP_TO_NEXT | PlaybackState.ACTION_SKIP_TO_PREVIOUS |
                        PlaybackState.ACTION_STOP).build());
        if (foreground) getSystemService(NotificationManager.class).notify(NOTIFICATION, notification());
    }

    private PendingIntent control(String action, int request) {
        return PendingIntent.getService(this, request, new Intent(this, PlaybackService.class).setAction(action),
                PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private Notification notification() {
        boolean active = wantsPlayback;
        return new Notification.Builder(this, CHANNEL)
                .setSmallIcon(android.R.drawable.ic_media_play)
                .setContentTitle(track == null ? "Music-attempt" : track.title)
                .setContentText(track == null ? "Offline playback" : track.artist)
                .setContentIntent(PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP | Intent.FLAG_ACTIVITY_SINGLE_TOP),
                        PendingIntent.FLAG_IMMUTABLE))
                .setOnlyAlertOnce(true)
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .addAction(new Notification.Action.Builder(android.graphics.drawable.Icon.createWithResource(this, android.R.drawable.ic_media_previous), "Previous", control(PREVIOUS, 1)).build())
                .addAction(new Notification.Action.Builder(android.graphics.drawable.Icon.createWithResource(this,
                        active ? android.R.drawable.ic_media_pause : android.R.drawable.ic_media_play), active ? "Pause" : "Play", control(TOGGLE, 2)).build())
                .addAction(new Notification.Action.Builder(android.graphics.drawable.Icon.createWithResource(this, android.R.drawable.ic_media_next), "Next", control(NEXT, 3)).build())
                .setStyle(new Notification.MediaStyle().setMediaSession(session.getSessionToken()).setShowActionsInCompactView(0, 1, 2))
                .build();
    }

    @Override public void onDestroy() {
        releasePlayer();
        abandonFocus();
        session.release();
        super.onDestroy();
    }
}
