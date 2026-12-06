package com.musicattempt.player;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import org.json.JSONException;
import org.json.JSONObject;

import javax.net.ssl.HttpsURLConnection;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ConnectException;
import java.net.URI;
import java.net.SocketTimeoutException;
import java.net.UnknownHostException;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Iterator;
import java.util.Locale;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

public final class SpineRuntime {
    private static final Handler MAIN = new Handler(Looper.getMainLooper());
    private static final ExecutorService NETWORK = Executors.newFixedThreadPool(8);
    private final CountDownLatch done = new CountDownLatch(1);
    private WebView web;
    private Object value;
    private String error;
    private int requests;
    private boolean started, finished;

    static Object run(Context context, String source, String action, Object argument, JSONObject settings) throws IOException {
        if (Looper.myLooper() == Looper.getMainLooper()) throw new IOException("Module execution requires a worker thread.");
        SpineRuntime runner = new SpineRuntime();
        try {
            JSONObject command = new JSONObject().put("source", source).put("action", action)
                    .put("argument", argument).put("values", settings);
            String html;
            try (InputStream input = context.getAssets().open("runner.html")) {
                ByteArrayOutputStream buffer = new ByteArrayOutputStream();
                ModuleCatalog.copy(input, buffer, ModuleCatalog.MANIFEST_LIMIT);
                html = new String(buffer.toByteArray(), StandardCharsets.UTF_8);
            }
            Context application = context.getApplicationContext();
            MAIN.post(() -> runner.start(application, html, command));
            if (!runner.done.await(180, TimeUnit.SECONDS)) throw new IOException("The module operation timed out.");
            if (runner.error != null) throw new IOException(runner.error);
            return runner.value;
        } catch (JSONException e) {
            throw new IOException("Couldn't prepare the module operation.", e);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IOException("The module operation was cancelled.");
        } finally {
            MAIN.post(runner::close);
        }
    }

    private void start(Context context, String html, JSONObject command) {
        if (finished) return;
        try {
            web = new WebView(context);
            web.getSettings().setJavaScriptEnabled(true);
            web.getSettings().setAllowFileAccess(false);
            web.getSettings().setAllowContentAccess(false);
            web.getSettings().setBlockNetworkLoads(true);
            web.getSettings().setDomStorageEnabled(false);
            web.setWebViewClient(new WebViewClient() {
                @Override public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                    return !"about".equals(request.getUrl().getScheme());
                }

                @Override public WebResourceResponse shouldInterceptRequest(WebView view, WebResourceRequest request) {
                    if ("about".equals(request.getUrl().getScheme())) return null;
                    return new WebResourceResponse("text/plain", "utf-8", new ByteArrayInputStream(new byte[0]));
                }

                @Override public boolean onRenderProcessGone(WebView view, android.webkit.RenderProcessGoneDetail detail) {
                    complete(null, "The module renderer stopped.");
                    close();
                    return true;
                }
            });
            web.addJavascriptInterface(new Channel(command), "ModuleRunner");
            web.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null);
        } catch (RuntimeException e) {
            complete(null, "Android WebView could not start the module runtime.");
        }
    }

    public final class Channel {
        private final JSONObject command;
        Channel(JSONObject command) { this.command = command; }

        @JavascriptInterface public void post(String payload) {
            if (payload == null || payload.length() > 524288) return;
            MAIN.post(() -> {
                if (finished || web == null) return;
                try {
                    JSONObject message = new JSONObject(payload);
                    switch (message.optString("kind")) {
                        case "ready":
                            if (!started) {
                                started = true;
                                web.evaluateJavascript("window.musicAttemptStart(" + command + ")", null);
                            }
                            break;
                        case "done":
                            if (started) complete(message.opt("value"), message.isNull("error") ? null : message.optString("error"));
                            break;
                        case "fetch":
                            if (!started) break;
                            if (++requests > 128) {
                                complete(null, "The module made too many requests.");
                                break;
                            }
                            NETWORK.execute(() -> {
                                JSONObject response = fetch(message);
                                MAIN.post(() -> {
                                    if (!finished && web != null) web.evaluateJavascript("window.musicAttemptResponse(" + response + ")", null);
                                });
                            });
                            break;
                        default:
                            break;
                    }
                } catch (JSONException ignored) {
                    complete(null, "The module sent an invalid message.");
                }
            });
        }
    }

    private static JSONObject fetch(JSONObject message) {
        JSONObject result = new JSONObject();
        HttpsURLConnection connection = null;
        try {
            result.put("kind", "response").put("id", message.getInt("id"));
            URI url = ModuleCatalog.https(message.getString("url"));
            String method = message.optString("method", "GET").toUpperCase(Locale.ROOT);
            if (!Arrays.asList("GET", "HEAD", "POST", "PUT", "DELETE", "PATCH").contains(method)) throw new IOException();
            connection = (HttpsURLConnection)url.toURL().openConnection();
            connection.setInstanceFollowRedirects(false);
            connection.setConnectTimeout(12000);
            connection.setReadTimeout(15000);
            connection.setRequestMethod(method);
            JSONObject headers = message.optJSONObject("headers");
            if (headers != null) for (Iterator<String> keys = headers.keys(); keys.hasNext();) {
                String key = keys.next();
                String header = headers.getString(key);
                if (key.matches("[A-Za-z0-9-]{1,75}") && header.length() <= 8192 &&
                        !Arrays.asList("host", "cookie", "content-length", "transfer-encoding", "connection").contains(key.toLowerCase(Locale.ROOT))) {
                    connection.setRequestProperty(key, header);
                }
            }
            if (!message.isNull("body") && !"GET".equals(method) && !"HEAD".equals(method)) {
                byte[] body = Base64.decode(message.getString("body"), Base64.DEFAULT);
                if (body.length > 262144) throw new IOException();
                connection.setDoOutput(true);
                try (OutputStream output = connection.getOutputStream()) { output.write(body); }
            }
            int status = connection.getResponseCode();
            String location = connection.getHeaderField("Location");
            JSONObject responseHeaders = new JSONObject();
            String contentType = connection.getContentType();
            if (contentType != null) responseHeaders.put("content-type", contentType);
            if (location != null) responseHeaders.put("location", location);
            boolean redirect = location != null && Arrays.asList(301, 302, 303, 307, 308).contains(status);
            try (InputStream input = redirect || "HEAD".equals(method) ? null
                    : status >= 400 ? connection.getErrorStream() : connection.getInputStream()) {
                ByteArrayOutputStream body = new ByteArrayOutputStream();
                byte[] chunk = new byte[16384];
                if (input != null) for (int count; (count = input.read(chunk)) != -1;) {
                    if (body.size() + count > 2 * 1024 * 1024) {
                        return result.put("error", "The module server response was too large.");
                    }
                    body.write(chunk, 0, count);
                }
                result.put("status", status).put("bodyBase64", Base64.encodeToString(body.toByteArray(), Base64.NO_WRAP))
                        .put("headers", responseHeaders);
            }
        } catch (IOException | JSONException | RuntimeException e) {
            try { result.put("error", networkError(e)); }
            catch (JSONException ignored) { /* Fixed string and key are valid JSON. */ }
        } finally {
            if (connection != null) connection.disconnect();
        }
        return result;
    }

    private static String networkError(Exception error) {
        if (error instanceof UnknownHostException) return "The module server's address could not be found.";
        if (error instanceof SocketTimeoutException) return "The module server took too long to respond.";
        if (error instanceof javax.net.ssl.SSLException) return "The secure connection to the module server failed.";
        if (error instanceof ConnectException) return "Could not connect to the module server.";
        return "A module network request failed.";
    }

    private void complete(Object result, String failure) {
        if (finished) return;
        value = result;
        error = failure;
        finished = true;
        done.countDown();
    }

    private void close() {
        finished = true;
        if (web != null) {
            web.removeJavascriptInterface("ModuleRunner");
            web.destroy();
            web = null;
        }
    }
}
