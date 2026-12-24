// SPDX-License-Identifier: GPL-3.0-or-later

// The Local game's Android side: a Godot 4 Android plugin (v2 format) that starts a LocalOnlyHotspot with one
// call (the phone opens its own Wi-Fi, no mobile data used) and tells GDScript its network name and password, so the
// portal can show them with a QR code. Also gives the gateway of the Wi-Fi this phone is on (the hosting phone, when it
// joined someone's hotspot). The joining side (one-tap Local join): scan() opens a bundled ZXing scan screen (it asks
// for the camera permission) and returns the QR text; join_wifi() connects the app to that Wi-Fi (WifiNetworkSpecifier) and binds the
// process to it. Built by portal/export.sh --android into an AAR the export plugin (addons/local_hotspot) adds.
// GDScript: Engine.get_singleton("LocalHotspot"): start(), stop(), gateway(), wifi_links(), scan(), join_wifi(ssid, password,
// security), release_wifi(), exit_reasons(), open_settings(page), share_file(path, mime), share_text(text); signals started(ssid, password), failed(reason), stopped(), scanned(text),
// scan_failed(reason), wifi_joined(gateway), wifi_failed(reason). Every reason is a code the portal words
// (portal/project/notices.gd REASONS): "no_activity", "permission", "incompatible", "timeout", "declined", "no_host", "lost", "cancelled",
// or "other", then, when Android said something, "|" and its own words (for the crash log and the
// dialog's "Copy the details", never shown as the message).
package com.tetherwalk.localhotspot;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.ApplicationExitInfo;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.ConnectivityManager;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.NetworkRequest;
import android.net.RouteInfo;
import android.net.Uri;
import android.net.wifi.SoftApConfiguration;
import android.net.wifi.WifiConfiguration;
import android.net.wifi.WifiManager;
import android.net.wifi.WifiNetworkSpecifier;
import android.os.Build;
import android.os.Environment;
import android.os.Handler;
import android.provider.MediaStore;
import android.provider.Settings;
import android.os.Looper;
import android.util.Log;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.Inet4Address;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

import com.google.zxing.client.android.Intents;
import com.google.zxing.integration.android.IntentIntegrator;
import com.google.zxing.integration.android.IntentResult;

import org.godotengine.godot.Godot;
import org.godotengine.godot.plugin.GodotPlugin;
import org.godotengine.godot.plugin.SignalInfo;
import org.godotengine.godot.plugin.UsedByGodot;

public class LocalHotspot extends GodotPlugin {
	private static final int PERMISSION_REQUEST = 7777;
	private WifiManager.LocalOnlyHotspotReservation reservation;
	private boolean startAfterPermission;
	private ConnectivityManager.NetworkCallback wifiCallback;
	private boolean wifiAnnounced;

	// Signals go through here: Godot queues them to its own thread, and nothing thrown may escape onto Android's main thread
	// (a callback's exception there ends the app).
	private void emit(String name, Object... args) {
		try {
			emitSignal(name, args);
		} catch (RuntimeException e) {
			Log.w("LocalHotspot", "could not emit " + name, e);
		}
	}

	// "code" or "code|raw words": the portal splits it at the first "|" and treats a code it does not know as "other"
	static String reason(String code, String raw) {
		return raw == null || raw.isEmpty() || "null".equals(raw) ? code : code + "|" + raw;
	}

	public LocalHotspot(Godot godot) {
		super(godot);
	}

	@Override
	public String getPluginName() {
		return "LocalHotspot";
	}

	@Override
	public Set<SignalInfo> getPluginSignals() {
		Set<SignalInfo> s = new HashSet<>();
		s.add(new SignalInfo("started", String.class, String.class));
		s.add(new SignalInfo("failed", String.class));
		s.add(new SignalInfo("stopped"));
		s.add(new SignalInfo("scanned", String.class));
		s.add(new SignalInfo("scan_failed", String.class));
		s.add(new SignalInfo("wifi_joined", String.class));
		s.add(new SignalInfo("wifi_failed", String.class));
		return s;
	}

	// Android 13+: NEARBY_WIFI_DEVICES (declared "neverForLocation"); Android 8-12: location (and Location turned on).
	private String[] missingPermissions(Activity a) {
		String[] need = Build.VERSION.SDK_INT >= 33
				? new String[] { "android.permission.NEARBY_WIFI_DEVICES" }
				: new String[] { "android.permission.ACCESS_FINE_LOCATION", "android.permission.ACCESS_COARSE_LOCATION" };
		List<String> missing = new ArrayList<>();
		for (String p : need) {
			if (a.checkSelfPermission(p) != PackageManager.PERMISSION_GRANTED) {
				missing.add(p);
			}
		}
		return missing.toArray(new String[0]);
	}

	@UsedByGodot
	public synchronized void start() {
		Activity a = getActivity();
		if (a == null) {
			emit("failed", reason("no_activity", ""));
			return;
		}
		if (reservation != null) { // already on: say so again
			emitStarted();
			return;
		}
		String[] missing = missingPermissions(a);
		if (missing.length > 0) {
			startAfterPermission = true;
			a.requestPermissions(missing, PERMISSION_REQUEST);
			return;
		}
		WifiManager wm = (WifiManager) a.getApplicationContext().getSystemService(Context.WIFI_SERVICE);
		try {
			// These run on Android's main thread while Godot's thread may be in start()/stop(): same lock, nothing thrown escapes.
			wm.startLocalOnlyHotspot(new WifiManager.LocalOnlyHotspotCallback() {
				private WifiManager.LocalOnlyHotspotReservation mine;

				@Override
				public void onStarted(WifiManager.LocalOnlyHotspotReservation r) {
					synchronized (LocalHotspot.this) {
						mine = r;
						reservation = r;
						emitStarted();
					}
				}

				@Override
				public void onStopped() { // Android stopped it (the phone slept, another app took the Wi-Fi...)
					synchronized (LocalHotspot.this) {
						if (reservation == mine) {
							reservation = null;
						}
						emit("stopped");
					}
				}

				@Override
				public void onFailed(int androidCode) {
					emit("failed", failure(androidCode));
				}
			}, new Handler(Looper.getMainLooper()));
		} catch (RuntimeException e) { // SecurityException (permission, Location off), IllegalStateException
			emit("failed", reason("other", String.valueOf(e.getMessage())));
		}
	}

	@Override
	public synchronized void onMainRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
		if (requestCode != PERMISSION_REQUEST || !startAfterPermission) {
			return;
		}
		startAfterPermission = false;
		Activity a = getActivity();
		if (a != null && missingPermissions(a).length == 0) {
			start();
		} else {
			emit("failed", reason("permission", "permission denied"));
		}
	}

	@UsedByGodot
	public synchronized void stop() {
		if (reservation != null) {
			reservation.close();
			reservation = null;
		}
	}

	// The gateway of the Wi-Fi this phone is connected to (the phone that opened the hotspot), or "".
	@UsedByGodot
	public String gateway() {
		Activity a = getActivity();
		if (a == null) {
			return "";
		}
		ConnectivityManager cm = (ConnectivityManager) a.getSystemService(Context.CONNECTIVITY_SERVICE);
		for (Network n : cm.getAllNetworks()) { // not just the active one: a hotspot without internet is not the default
			NetworkCapabilities nc = cm.getNetworkCapabilities(n);
			LinkProperties lp = cm.getLinkProperties(n);
			if (nc == null || lp == null || !nc.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
				continue;
			}
			String g = gatewayOf(lp);
			if (!g.isEmpty()) {
				return g;
			}
		}
		return "";
	}

	// Every Wi-Fi network this phone is on, as a JSON array: [{"gateway": "192.168.0.1", "internet": true}, ...]. gateway() alone
	// cannot tell the host phone from a home router: both are "the gateway". "internet" is Android's own verdict
	// (NET_CAPABILITY_VALIDATED): a LocalOnlyHotspot never has internet, a router that gives it is never the host. The portal takes
	// a gateway as the host only on a Wi-Fi without internet and otherwise finds the host on the network.
	@UsedByGodot
	public String wifi_links() {
		Activity a = getActivity();
		if (a == null) {
			return "[]";
		}
		StringBuilder out = new StringBuilder("[");
		try {
			ConnectivityManager cm = (ConnectivityManager) a.getSystemService(Context.CONNECTIVITY_SERVICE);
			for (Network n : cm.getAllNetworks()) {
				NetworkCapabilities nc = cm.getNetworkCapabilities(n);
				LinkProperties lp = cm.getLinkProperties(n);
				if (nc == null || lp == null || !nc.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
					continue;
				}
				if (out.length() > 1) {
					out.append(',');
				}
				// gatewayOf gives a dotted IPv4 address or "": nothing in it needs escaping
				out.append("{\"gateway\":\"").append(gatewayOf(lp)).append("\",\"internet\":")
						.append(nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)).append('}');
			}
		} catch (RuntimeException e) { // a network that went away while it was read
			Log.w("LocalHotspot", "wifi_links", e);
			return "[]";
		}
		return out.append(']').toString();
	}

	// The IPv4 gateway of one network: its default route, else any route with a gateway, else its DHCP server (the phone
	// that opened a hotspot is both).
	private static String gatewayOf(LinkProperties lp) {
		for (RouteInfo r : lp.getRoutes()) {
			if (r.isDefaultRoute() && r.getGateway() instanceof Inet4Address) {
				return r.getGateway().getHostAddress();
			}
		}
		for (RouteInfo r : lp.getRoutes()) {
			if (r.hasGateway() && r.getGateway() instanceof Inet4Address) {
				return r.getGateway().getHostAddress();
			}
		}
		if (Build.VERSION.SDK_INT >= 30 && lp.getDhcpServerAddress() instanceof Inet4Address) {
			return lp.getDhcpServerAddress().getHostAddress();
		}
		return "";
	}

	// Opens the ZXing scan screen (bundled in the APK, no Google services involved) for QR codes and answers with the scanned
	// text (scanned) or why not (scan_failed; "cancelled" when the player backed out).
	// The scan screen asks for the camera permission itself.
	@UsedByGodot
	public void scan() {
		Activity a = getActivity();
		if (a == null) {
			emit("scan_failed", reason("no_activity", ""));
			return;
		}
		// Godot calls plugins from its render thread: the scan screen is started on the UI thread, and whatever goes wrong there is
		// reported (an exception on another thread would end in silence, the screen waiting for an answer).
		a.runOnUiThread(() -> {
			try {
				Intent i = new IntentIntegrator(a)
						.setDesiredBarcodeFormats(IntentIntegrator.QR_CODE)
						.setBeepEnabled(false)
						.setOrientationLocked(false)
						.createScanIntent();
				a.startActivityForResult(i, IntentIntegrator.REQUEST_CODE);
			} catch (RuntimeException e) {
				emit("scan_failed", reason("other", String.valueOf(e.getMessage())));
			}
		});
	}

	@Override
	public void onMainActivityResult(int requestCode, int resultCode, Intent data) {
		super.onMainActivityResult(requestCode, resultCode, data);
		if (requestCode != IntentIntegrator.REQUEST_CODE) {
			return;
		}
		IntentResult r = IntentIntegrator.parseActivityResult(requestCode, resultCode, data);
		if (r != null && r.getContents() != null) {
			emit("scanned", r.getContents());
		} else if (data != null && data.getBooleanExtra(Intents.Scan.MISSING_CAMERA_PERMISSION, false)) {
			emit("scan_failed", reason("other", "camera permission refused"));
		} else {
			emit("scan_failed", reason("cancelled", ""));
		}
	}

	// Connects this app (not the whole phone) to a Wi-Fi network and binds the process to it, so the sockets of the portal
	// go over it. security: "open", "wpa2" or "wpa3". Android shows its own "connect to ..." prompt. Answers wifi_joined
	// with the network's gateway (the hosting phone), or wifi_failed with a sentence.
	@UsedByGodot
	public synchronized void join_wifi(String ssid, String password, String security) {
		Activity a = getActivity();
		if (a == null) {
			emit("wifi_failed", reason("no_activity", ""));
			return;
		}
		release_wifi();
		ConnectivityManager cm = (ConnectivityManager) a.getSystemService(Context.CONNECTIVITY_SERVICE);
		NetworkRequest req;
		try { // a bad name or password throws here, on Godot's thread: it must come back as wifi_failed, not as a JNI exception
			WifiNetworkSpecifier.Builder spec = new WifiNetworkSpecifier.Builder().setSsid(ssid);
			if (security.equals("wpa3")) {
				spec.setWpa3Passphrase(password);
			} else if (security.equals("wpa2")) {
				spec.setWpa2Passphrase(password);
			}
			req = new NetworkRequest.Builder()
					.addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
					.removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) // the hotspot has none
					.setNetworkSpecifier(spec.build())
					.build();
		} catch (RuntimeException e) {
			emit("wifi_failed", reason("other", String.valueOf(e.getMessage())));
			return;
		}
		Handler main = new Handler(Looper.getMainLooper());
		wifiAnnounced = false;
		// The callbacks run on Android's main thread while Godot's thread may be in join_wifi()/release_wifi(): they take the same
		// lock, act only while they are the current request, and let nothing thrown escape (it would end the app).
		ConnectivityManager.NetworkCallback cb = new ConnectivityManager.NetworkCallback() {
			@Override
			public void onAvailable(Network n) {
				synchronized (LocalHotspot.this) {
					if (wifiCallback != this) {
						return; // a request let go meanwhile must not bind the app to its network
					}
					try {
						cm.bindProcessToNetwork(n);
					} catch (RuntimeException e) {
						Log.w("LocalHotspot", "bindProcessToNetwork", e);
					}
					main.postDelayed(() -> announce(this, cm, n), 4000); // the link's details usually came by then
				}
			}

			@Override
			public void onLinkPropertiesChanged(Network n, LinkProperties lp) {
				synchronized (LocalHotspot.this) {
					String g = gatewayOf(lp);
					if (!g.isEmpty() && wifiCallback == this && !wifiAnnounced) {
						wifiAnnounced = true;
						emit("wifi_joined", g);
					}
				}
			}

			@Override
			public void onUnavailable() {
				synchronized (LocalHotspot.this) {
					if (wifiCallback == this) {
						release_wifi();
						emit("wifi_failed", reason("declined", "that Wi-Fi was not joined (declined, out of range or wrong password)"));
					}
				}
			}

			@Override
			public void onLost(Network n) { // the host's hotspot went, or this phone slept: the process is unbound at once
				synchronized (LocalHotspot.this) {
					if (wifiCallback == this) {
						release_wifi();
						emit("wifi_failed", reason("lost", "the Wi-Fi connection was lost"));
					}
				}
			}
		};
		wifiCallback = cb;
		try {
			cm.requestNetwork(req, cb, main);
		} catch (RuntimeException e) { // SecurityException, or too many requests
			wifiCallback = null;
			emit("wifi_failed", reason("other", String.valueOf(e.getMessage())));
			return;
		}
		main.postDelayed(() -> { // the player never answered the prompt
			synchronized (LocalHotspot.this) {
				if (wifiCallback == cb && !wifiAnnounced) {
					release_wifi();
					emit("wifi_failed", reason("timeout", "timed out waiting for the Wi-Fi"));
				}
			}
		}, 90000);
	}

	private synchronized void announce(ConnectivityManager.NetworkCallback cb, ConnectivityManager cm, Network n) {
		if (wifiCallback != cb || wifiAnnounced) {
			return;
		}
		String g;
		try {
			LinkProperties lp = cm.getLinkProperties(n);
			g = lp == null ? "" : gatewayOf(lp);
		} catch (RuntimeException e) {
			g = "";
		}
		if (g.isEmpty()) {
			release_wifi();
			emit("wifi_failed", reason("no_host", "joined the Wi-Fi but could not find the hosting phone on it"));
		} else {
			wifiAnnounced = true;
			emit("wifi_joined", g);
		}
	}

	// Lets go of the Wi-Fi joined by join_wifi: the process uses the phone's default network again. The process is unbound even
	// when no request is known here (a binding left over by a plugin instance that is gone would route every socket to a dead network).
	@UsedByGodot
	public synchronized void release_wifi() {
		Activity a = getActivity();
		if (a == null) {
			return;
		}
		ConnectivityManager cm = (ConnectivityManager) a.getSystemService(Context.CONNECTIVITY_SERVICE);
		ConnectivityManager.NetworkCallback cb = wifiCallback;
		wifiCallback = null;
		try {
			if (cb != null || cm.getBoundNetworkForProcess() != null) {
				cm.bindProcessToNetwork(null);
			}
		} catch (RuntimeException e) {
			Log.w("LocalHotspot", "unbind", e);
		}
		if (cb != null) {
			try {
				cm.unregisterNetworkCallback(cb);
			} catch (RuntimeException ignored) { // already gone
			}
		}
	}

	// The dialogs' "Open Android settings" / "Open Wi-Fi settings": page "wifi" opens the Wi-Fi list, anything else this app's own
	// settings page (permissions). Nothing happens without a foreground activity.
	@UsedByGodot
	public void open_settings(String page) {
		Activity a = getActivity();
		if (a == null) {
			return;
		}
		try {
			Intent i = "wifi".equals(page) ? new Intent(Settings.ACTION_WIFI_SETTINGS)
					: new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + a.getPackageName()));
			a.startActivity(i);
		} catch (RuntimeException e) {
			Log.w("LocalHotspot", "open settings", e);
		}
	}

	// "Share invite": hands a text (the invitation link) to Android's share sheet, so a chat app is one tap. Returns "" when the sheet is on
	// its way, else a reason code ("no_activity", "missing" for no text); the portal then copies the text. No file, no permission, every version.
	@UsedByGodot
	public String share_text(String text) {
		Activity a = getActivity();
		if (a == null) {
			return "no_activity";
		}
		if (text == null || text.isEmpty()) {
			return "missing";
		}
		final Intent send = new Intent(Intent.ACTION_SEND);
		send.setType("text/plain");
		send.putExtra(Intent.EXTRA_TEXT, text);
		final Intent chooser = Intent.createChooser(send, null);
		a.runOnUiThread(() -> { // startActivity belongs on the main thread; nothing thrown may escape onto it
			try {
				a.startActivity(chooser);
			} catch (RuntimeException e) {
				Log.w("LocalHotspot", "share_text", e);
			}
		});
		return "";
	}

	// "Send the report": shares a file of the app's own storage (the report zip) through Android's share sheet, so WhatsApp is one tap.
	// Returns "" when the sheet is on its way, else a reason code ("no_activity", "old_android", "missing", "other|words"); the portal then
	// falls back to its own save dialog. The URI route is MediaStore Downloads (Android 10+): the file is copied into the Downloads
	// collection, which needs no permission, no androidx and no manifest entry (a FileProvider needs all three, and this plugin is compiled
	// with javac against android.jar and godot-lib only, with no Gradle). The copy also stays in Downloads, so the tester can find it again.
	@UsedByGodot
	public String share_file(String path, String mime) {
		Activity a = getActivity();
		if (a == null) {
			return "no_activity";
		}
		if (Build.VERSION.SDK_INT < 29) {
			return "old_android";
		}
		File f = new File(path);
		if (!f.isFile()) {
			return "missing";
		}
		final Uri uri;
		try {
			ContentResolver cr = a.getContentResolver();
			ContentValues v = new ContentValues();
			v.put(MediaStore.MediaColumns.DISPLAY_NAME, f.getName());
			v.put(MediaStore.MediaColumns.MIME_TYPE, mime);
			v.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS);
			Uri made = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
			if (made == null) {
				return reason("other", "no uri");
			}
			try (InputStream in = new FileInputStream(f); OutputStream out = cr.openOutputStream(made)) {
				if (out == null) {
					return reason("other", "no stream");
				}
				byte[] buf = new byte[65536];
				int n;
				while ((n = in.read(buf)) > 0) {
					out.write(buf, 0, n);
				}
			}
			uri = made;
		} catch (IOException | RuntimeException e) {
			Log.w("LocalHotspot", "share_file", e);
			return reason("other", String.valueOf(e));
		}
		final Intent send = new Intent(Intent.ACTION_SEND);
		send.setType(mime);
		send.putExtra(Intent.EXTRA_STREAM, uri);
		send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
		final Intent chooser = Intent.createChooser(send, null);
		a.runOnUiThread(() -> { // startActivity belongs on the main thread; nothing thrown may escape onto it
			try {
				a.startActivity(chooser);
			} catch (RuntimeException e) {
				Log.w("LocalHotspot", "share sheet", e);
			}
		});
		return "";
	}

	// Self-update (portal/project/update_check.gd): hands an APK the portal already downloaded and checked to the system installer. Returns ""
	// when the installer is on its way; "need_permission" when this app may not install packages yet (the "install unknown apps" page for this
	// app is opened and the player presses Update again); else "no_activity", "old_android", "missing" or "other|words". Same URI route as
	// share_file (MediaStore Downloads copy, no FileProvider). The installer's own screen is the player's last tap: nothing installs silently.
	@UsedByGodot
	public String install_apk(String path) {
		Activity a = getActivity();
		if (a == null) {
			return "no_activity";
		}
		if (Build.VERSION.SDK_INT < 29) {
			return "old_android";
		}
		File f = new File(path);
		if (!f.isFile()) {
			return "missing";
		}
		if (Build.VERSION.SDK_INT >= 26 && !a.getPackageManager().canRequestPackageInstalls()) {
			final Intent allow = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:" + a.getPackageName()));
			a.runOnUiThread(() -> {
				try {
					a.startActivity(allow);
				} catch (RuntimeException e) {
					Log.w("LocalHotspot", "allow installs page", e);
				}
			});
			return "need_permission";
		}
		final Uri uri;
		try {
			ContentResolver cr = a.getContentResolver();
			ContentValues v = new ContentValues();
			v.put(MediaStore.MediaColumns.DISPLAY_NAME, f.getName());
			v.put(MediaStore.MediaColumns.MIME_TYPE, "application/vnd.android.package-archive");
			v.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS);
			Uri made = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
			if (made == null) {
				return reason("other", "no uri");
			}
			try (InputStream in = new FileInputStream(f); OutputStream out = cr.openOutputStream(made)) {
				if (out == null) {
					return reason("other", "no stream");
				}
				byte[] buf = new byte[65536];
				int n;
				while ((n = in.read(buf)) > 0) {
					out.write(buf, 0, n);
				}
			}
			uri = made;
		} catch (IOException | RuntimeException e) {
			Log.w("LocalHotspot", "install_apk", e);
			return reason("other", String.valueOf(e));
		}
		final Intent view = new Intent(Intent.ACTION_VIEW);
		view.setDataAndType(uri, "application/vnd.android.package-archive");
		view.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
		a.runOnUiThread(() -> {
			try {
				a.startActivity(view);
			} catch (RuntimeException e) {
				Log.w("LocalHotspot", "installer", e);
			}
		});
		return "";
	}

	// Why this app's last processes ended, newest first, one per line (Android 11+; "" before): crash, native crash, low memory,
	// not responding, killed by the user... For the crash report in Settings > About; nothing leaves the phone.
	@UsedByGodot
	public String exit_reasons() {
		Activity a = getActivity();
		if (a == null || Build.VERSION.SDK_INT < 30) {
			return "";
		}
		StringBuilder out = new StringBuilder();
		try {
			ActivityManager am = (ActivityManager) a.getSystemService(Context.ACTIVITY_SERVICE);
			for (ApplicationExitInfo e : am.getHistoricalProcessExitReasons(null, 0, 5)) {
				out.append(new java.util.Date(e.getTimestamp())).append(": ").append(exitReason(e.getReason()))
						.append(" (status ").append(e.getStatus()).append(", importance ").append(e.getImportance())
						.append(", ").append(e.getPss() / 1024).append(" MB)");
				if (e.getDescription() != null) {
					out.append(" ").append(e.getDescription());
				}
				out.append('\n');
			}
		} catch (RuntimeException e) {
			out.append("could not read: ").append(e.getMessage());
		}
		return out.toString();
	}

	private static String exitReason(int r) {
		switch (r) {
			case ApplicationExitInfo.REASON_CRASH: return "crash (Java)";
			case ApplicationExitInfo.REASON_CRASH_NATIVE: return "crash (native)";
			case ApplicationExitInfo.REASON_ANR: return "not responding (ANR)";
			case ApplicationExitInfo.REASON_LOW_MEMORY: return "low memory";
			case ApplicationExitInfo.REASON_EXIT_SELF: return "closed itself";
			case ApplicationExitInfo.REASON_SIGNALED: return "signaled";
			case ApplicationExitInfo.REASON_USER_REQUESTED: return "stopped by the user";
			case ApplicationExitInfo.REASON_USER_STOPPED: return "stopped by the user";
			case ApplicationExitInfo.REASON_EXCESSIVE_RESOURCE_USAGE: return "excessive resource usage";
			case ApplicationExitInfo.REASON_INITIALIZATION_FAILURE: return "initialization failure";
			case ApplicationExitInfo.REASON_PERMISSION_CHANGE: return "permission changed";
			case ApplicationExitInfo.REASON_DEPENDENCY_DIED: return "dependency died";
			case ApplicationExitInfo.REASON_OTHER: return "other (system)";
			case 14: return "frozen, then ended (freezer)"; // REASON_FREEZER, Android 14
			default: return "reason " + r;
		}
	}

	@SuppressWarnings("deprecation")
	private synchronized void emitStarted() {
		// a copy: onStopped (main thread) may clear the field while start() (Godot's thread) is here, which used to be a null pointer
		WifiManager.LocalOnlyHotspotReservation r = reservation;
		if (r == null) {
			emit("stopped");
			return;
		}
		String ssid;
		String password;
		try {
			if (Build.VERSION.SDK_INT >= 30) {
				SoftApConfiguration c = r.getSoftApConfiguration();
				ssid = c.getSsid();
				password = c.getPassphrase();
			} else {
				WifiConfiguration c = r.getWifiConfiguration();
				ssid = c.SSID;
				password = c.preSharedKey;
			}
		} catch (RuntimeException e) { // a reservation closed meanwhile
			emit("failed", reason("other", String.valueOf(e.getMessage())));
			return;
		}
		emit("started", unquote(ssid), unquote(password));
	}

	private static String unquote(String s) {
		if (s == null) {
			return "";
		}
		return s.length() >= 2 && s.startsWith("\"") && s.endsWith("\"") ? s.substring(1, s.length() - 1) : s;
	}

	private static String failure(int androidCode) {
		switch (androidCode) {
			case WifiManager.LocalOnlyHotspotCallback.ERROR_NO_CHANNEL:
				return reason("other", "no free Wi-Fi channel");
			case WifiManager.LocalOnlyHotspotCallback.ERROR_TETHERING_DISALLOWED:
				return reason("other", "hotspots are not allowed on this phone");
			case WifiManager.LocalOnlyHotspotCallback.ERROR_INCOMPATIBLE_MODE:
				return reason("incompatible", "turn off the phone's own hotspot (tethering) first");
			default:
				return reason("other", "the hotspot could not start (" + androidCode + ")");
		}
	}
}
