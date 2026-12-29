package com.zirtech.zirtech_scanner

import android.Manifest
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Base64
import androidx.core.app.ActivityCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.nio.charset.StandardCharsets
import java.util.UUID
import java.util.concurrent.atomic.AtomicBoolean

class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "zirtech/bluetooth"
        private const val EVENT_CHANNEL = "zirtech/bluetooth/events"
        private const val LOCATION_EVENT_CHANNEL = "zirtech/location/events"
        private const val PERMISSION_REQUEST = 4107
        private const val LOCATION_PERMISSION_REQUEST = 4108
        private const val KML_CREATE_REQUEST = 4109
        private const val PNG_CREATE_REQUEST = 4110
        private const val CSV_CREATE_REQUEST = 4111
        private val SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
    }

    @Volatile private var socket: BluetoothSocket? = null
    @Volatile private var output: OutputStream? = null
    @Volatile private var eventSink: EventChannel.EventSink? = null
    @Volatile private var readerRunning = AtomicBoolean(false)
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPermissionAction: (() -> Unit)? = null
    @Volatile private var locationEventSink: EventChannel.EventSink? = null
    private var pendingLocationResult: MethodChannel.Result? = null
    private var pendingLocationAction: (() -> Unit)? = null
    private var locationManager: LocationManager? = null
    private var locationListener: LocationListener? = null
    private var pendingKmlResult: MethodChannel.Result? = null
    private var pendingKmlContents: String? = null
    private var pendingPngResult: MethodChannel.Result? = null
    private var pendingPngBytes: ByteArray? = null
    private var pendingCsvResult: MethodChannel.Result? = null
    private var pendingCsvContents: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getBondedDevices" -> withConnectPermission(result) {
                        try {
                            val adapter = bluetoothAdapter()
                            if (adapter == null) {
                                result.error("NO_BLUETOOTH", "This Android device has no Bluetooth adapter.", null)
                            } else if (!adapter.isEnabled) {
                                result.error("BLUETOOTH_OFF", "Turn on Bluetooth, then retry.", null)
                            } else {
                                val devices = adapter.bondedDevices.map { device ->
                                    mapOf("name" to (device.name ?: "Unnamed device"), "address" to device.address)
                                }
                                result.success(devices)
                            }
                        } catch (e: SecurityException) {
                            result.error("PERMISSION_DENIED", e.message, null)
                        }
                    }
                    "connect" -> {
                        val address = call.argument<String>("address")
                        if (address.isNullOrBlank()) {
                            result.error("BAD_ADDRESS", "A paired Bluetooth device address is required.", null)
                        } else {
                            withConnectPermission(result) { connectTo(address, result) }
                        }
                    }
                    "send" -> {
                        val text = call.argument<String>("text")
                        if (text == null) {
                            result.error("BAD_COMMAND", "Command text is missing.", null)
                        } else {
                            val currentOutput = output
                            if (currentOutput == null || socket?.isConnected != true) {
                                result.error("NOT_CONNECTED", "Connect to the ESP32 first.", null)
                            } else {
                                Thread {
                                    try {
                                        synchronized(this) {
                                            currentOutput.write(text.toByteArray(StandardCharsets.UTF_8))
                                            currentOutput.flush()
                                        }
                                        mainHandler.post { result.success(null) }
                                    } catch (e: IOException) {
                                        mainHandler.post { result.error("WRITE_FAILED", e.message, null) }
                                        emitEvent(JSONObject().put("event", "BT_DISCONNECTED").put("reason", e.message ?: "write failed").toString())
                                        closeSocket()
                                    }
                                }.start()
                            }
                        }
                    }
                    "disconnect" -> {
                        closeSocket()
                        result.success(null)
                    }
                    "startLocationTracking" -> withLocationPermission(result) {
                        startLocationTracking(result)
                    }
                    "stopLocationTracking" -> {
                        stopLocationTracking()
                        result.success(null)
                    }
                    "saveKml" -> {
                        val filename = call.argument<String>("filename")
                        val contents = call.argument<String>("contents")
                        if (filename.isNullOrBlank() || contents.isNullOrBlank()) {
                            result.error("BAD_KML", "KML filename or contents are empty.", null)
                        } else {
                            createKmlDocument(filename, contents, result)
                        }
                    }
                    "saveCsv" -> {
                        val filename = call.argument<String>("filename")
                        val contents = call.argument<String>("contents")
                        if (filename.isNullOrBlank() || contents.isNullOrBlank()) {
                            result.error("BAD_CSV", "CSV filename or contents are empty.", null)
                        } else {
                            createCsvDocument(filename, contents, result)
                        }
                    }
                    "savePng" -> {
                        val filename = call.argument<String>("filename")
                        val encoded = call.argument<String>("base64")
                        if (filename.isNullOrBlank() || encoded.isNullOrBlank()) {
                            result.error("BAD_PNG", "PNG filename or image data is empty.", null)
                        } else {
                            try {
                                val bytes = Base64.decode(encoded, Base64.DEFAULT)
                                if (bytes.isEmpty()) {
                                    result.error("BAD_PNG", "PNG image data is empty.", null)
                                } else {
                                    createPngDocument(filename, bytes, result)
                                }
                            } catch (e: IllegalArgumentException) {
                                result.error("BAD_PNG", "PNG image data is invalid.", null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, LOCATION_EVENT_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    locationEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    locationEventSink = null
                }
            })
    }

    private fun bluetoothAdapter(): BluetoothAdapter? {
        val manager = getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager
        return manager.adapter
    }

    private fun withConnectPermission(result: MethodChannel.Result, action: () -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            (ActivityCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED &&
                ActivityCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED)) {
            action()
            return
        }
        if (pendingPermissionResult != null) {
            result.error("PERMISSION_BUSY", "A Bluetooth permission request is already in progress.", null)
            return
        }
        pendingPermissionResult = result
        pendingPermissionAction = action
        val permissions = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_SCAN)
        } else {
            emptyArray()
        }
        if (permissions.isEmpty()) action?.invoke() else ActivityCompat.requestPermissions(this, permissions, PERMISSION_REQUEST)
    }

    private fun withLocationPermission(result: MethodChannel.Result, action: () -> Unit) {
        val fineGranted = ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val coarseGranted = ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
        if (fineGranted || coarseGranted) {
            action()
            return
        }
        if (pendingLocationResult != null) {
            result.error("PERMISSION_BUSY", "A location permission request is already in progress.", null)
            return
        }
        pendingLocationResult = result
        pendingLocationAction = action
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
            LOCATION_PERMISSION_REQUEST,
        )
    }

    @Deprecated("Deprecated by Android, retained for FlutterActivity permission callback")
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == LOCATION_PERMISSION_REQUEST) {
            val result = pendingLocationResult
            val action = pendingLocationAction
            pendingLocationResult = null
            pendingLocationAction = null
            if (grantResults.any { it == PackageManager.PERMISSION_GRANTED }) {
                action?.invoke()
            } else {
                result?.error("LOCATION_PERMISSION_DENIED", "Allow precise or approximate location to geotag scan samples.", null)
            }
            return
        }
        if (requestCode != PERMISSION_REQUEST) return
        val result = pendingPermissionResult
        val action = pendingPermissionAction
        pendingPermissionResult = null
        pendingPermissionAction = null
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            action?.invoke()
        } else {
            result?.error("PERMISSION_DENIED", "Allow Nearby devices / Bluetooth access to connect to the ESP32.", null)
        }
    }

    private fun startLocationTracking(result: MethodChannel.Result) {
        stopLocationTracking()
        val manager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val fineGranted = ActivityCompat.checkSelfPermission(this, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED
        val candidates = if (fineGranted) {
            listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER)
        } else {
            listOf(LocationManager.NETWORK_PROVIDER)
        }
        val providers = candidates.filter { provider ->
            try {
                manager.isProviderEnabled(provider)
            } catch (_: Exception) {
                false
            }
        }
        if (providers.isEmpty()) {
            result.error("LOCATION_DISABLED", "Turn on phone location services and retry the scan.", null)
            return
        }

        val listener = LocationListener { location -> emitLocation(location) }
        try {
            providers.forEach { provider ->
                manager.requestLocationUpdates(provider, 1000L, 1.0f, listener, Looper.getMainLooper())
            }
            locationManager = manager
            locationListener = listener
            val recentCutoff = System.currentTimeMillis() - 120_000L
            val lastKnown = providers.mapNotNull { provider ->
                try {
                    manager.getLastKnownLocation(provider)
                } catch (_: SecurityException) {
                    null
                }
            }.filter { it.time >= recentCutoff && it.accuracy.isFinite() }
                .minByOrNull { it.accuracy }
            lastKnown?.let { emitLocation(it) }
            result.success(true)
        } catch (e: SecurityException) {
            stopLocationTracking()
            result.error("LOCATION_PERMISSION_DENIED", e.message ?: "Location permission was denied.", null)
        } catch (e: IllegalArgumentException) {
            stopLocationTracking()
            result.error("LOCATION_UNAVAILABLE", e.message ?: "No location provider is available.", null)
        }
    }

    private fun emitLocation(location: Location) {
        if (!location.latitude.isFinite() || !location.longitude.isFinite()) return
        val event = JSONObject()
            .put("latitude", location.latitude)
            .put("longitude", location.longitude)
            .put("accuracy", location.accuracy.toDouble())
            .put("time", location.time)
            .toString()
        mainHandler.post { locationEventSink?.success(event) }
    }

    private fun stopLocationTracking() {
        val manager = locationManager
        val listener = locationListener
        locationManager = null
        locationListener = null
        if (manager != null && listener != null) {
            try {
                manager.removeUpdates(listener)
            } catch (_: SecurityException) {
                // Permission may have been revoked while the scan was active.
            }
        }
    }

    private fun createKmlDocument(filename: String, contents: String, result: MethodChannel.Result) {
        if (pendingKmlResult != null) {
            result.error("SAVE_BUSY", "A KML save dialog is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/vnd.google-earth.kml+xml"
            putExtra(Intent.EXTRA_TITLE, filename)
        }
        pendingKmlResult = result
        pendingKmlContents = contents
        try {
            startActivityForResult(intent, KML_CREATE_REQUEST)
        } catch (e: Exception) {
            pendingKmlResult = null
            pendingKmlContents = null
            result.error("SAVE_UNAVAILABLE", e.message ?: "Android file picker could not be opened.", null)
        }
    }

    private fun createPngDocument(filename: String, bytes: ByteArray, result: MethodChannel.Result) {
        if (pendingPngResult != null) {
            result.error("SAVE_BUSY", "A PNG save dialog is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "image/png"
            putExtra(Intent.EXTRA_TITLE, filename)
        }
        pendingPngResult = result
        pendingPngBytes = bytes
        try {
            startActivityForResult(intent, PNG_CREATE_REQUEST)
        } catch (e: Exception) {
            pendingPngResult = null
            pendingPngBytes = null
            result.error("SAVE_UNAVAILABLE", e.message ?: "Android file picker could not be opened.", null)
        }
    }

    private fun createCsvDocument(filename: String, contents: String, result: MethodChannel.Result) {
        if (pendingCsvResult != null) {
            result.error("SAVE_BUSY", "A CSV save dialog is already open.", null)
            return
        }
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "text/csv"
            putExtra(Intent.EXTRA_TITLE, filename)
        }
        pendingCsvResult = result
        pendingCsvContents = contents
        try {
            startActivityForResult(intent, CSV_CREATE_REQUEST)
        } catch (e: Exception) {
            pendingCsvResult = null
            pendingCsvContents = null
            result.error("SAVE_UNAVAILABLE", e.message ?: "Android file picker could not be opened.", null)
        }
    }

    @Deprecated("Deprecated Android callback retained for FlutterActivity compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == PNG_CREATE_REQUEST) {
            val result = pendingPngResult
            val bytes = pendingPngBytes
            pendingPngResult = null
            pendingPngBytes = null
            if (result == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(null)
                return
            }
            try {
                val uri = data.data!!
                val stream = contentResolver.openOutputStream(uri, "wt")
                    ?: throw IOException("Android could not open the selected destination.")
                stream.use { it.write(bytes ?: throw IOException("PNG data was lost.")) }
                result.success(uri.toString())
            } catch (e: Exception) {
                result.error("SAVE_FAILED", e.message ?: "Could not write the PNG file.", null)
            }
            return
        }
        if (requestCode == CSV_CREATE_REQUEST) {
            val result = pendingCsvResult
            val contents = pendingCsvContents
            pendingCsvResult = null
            pendingCsvContents = null
            if (result == null) return
            if (resultCode != Activity.RESULT_OK || data?.data == null) {
                result.success(null)
                return
            }
            try {
                val uri = data.data!!
                val stream = contentResolver.openOutputStream(uri, "wt")
                    ?: throw IOException("Android could not open the selected destination.")
                stream.use { it.write((contents ?: "").toByteArray(StandardCharsets.UTF_8)) }
                result.success(uri.toString())
            } catch (e: Exception) {
                result.error("SAVE_FAILED", e.message ?: "Could not write the CSV file.", null)
            }
            return
        }
        if (requestCode != KML_CREATE_REQUEST) return
        val result = pendingKmlResult
        val contents = pendingKmlContents
        pendingKmlResult = null
        pendingKmlContents = null
        if (result == null) return
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.success(null)
            return
        }
        try {
            val uri = data.data!!
            val stream = contentResolver.openOutputStream(uri, "wt")
                ?: throw IOException("Android could not open the selected destination.")
            stream.use { it.write((contents ?: "").toByteArray(StandardCharsets.UTF_8)) }
            result.success(uri.toString())
        } catch (e: Exception) {
            result.error("SAVE_FAILED", e.message ?: "Could not write the KML file.", null)
        }
    }

    private fun connectTo(address: String, result: MethodChannel.Result) {
        val adapter = bluetoothAdapter()
        if (adapter == null) {
            result.error("NO_BLUETOOTH", "This Android device has no Bluetooth adapter.", null)
            return
        }
        if (!adapter.isEnabled) {
            result.error("BLUETOOTH_OFF", "Turn on Bluetooth in Android Settings, then retry.", null)
            return
        }
        val device: BluetoothDevice = try {
            adapter.getRemoteDevice(address)
        } catch (e: IllegalArgumentException) {
            result.error("BAD_ADDRESS", "Invalid Bluetooth address.", null)
            return
        } catch (e: SecurityException) {
            result.error("PERMISSION_DENIED", e.message, null)
            return
        }

        try {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                ActivityCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_SCAN) == PackageManager.PERMISSION_GRANTED) {
                adapter.cancelDiscovery()
            }
        } catch (_: SecurityException) {
            // Discovery cancellation is optional; continue with the RFCOMM attempt.
        }
        closeSocket()
        Thread {
            var candidate: BluetoothSocket? = null
            try {
                var lastError: Exception? = null
                for (secure in listOf(true, false)) {
                    try {
                        val attempt = if (secure) {
                            device.createRfcommSocketToServiceRecord(SPP_UUID)
                        } else {
                            device.createInsecureRfcommSocketToServiceRecord(SPP_UUID)
                        }
                        attempt.connect()
                        candidate = attempt
                        lastError = null
                        break
                    } catch (e: Exception) {
                        lastError = e
                        try { candidate?.close() } catch (_: IOException) { }
                        candidate = null
                    }
                }
                lastError?.let { throw it }
                val connected = candidate ?: throw IOException("No RFCOMM socket was created.")
                socket = connected
                output = connected.outputStream
                readerRunning.set(true)
                mainHandler.post {
                    result.success(mapOf("name" to (device.name ?: "Zirtech ESP32"), "address" to device.address))
                }
                readLines(connected.inputStream)
            } catch (e: Exception) {
                try {
                    candidate?.close()
                } catch (_: IOException) {
                }
                socket = null
                output = null
                readerRunning.set(false)
                mainHandler.post { result.error("CONNECT_FAILED", e.message ?: "Could not open SPP connection.", null) }
            }
        }.start()
    }

    private fun readLines(input: InputStream) {
        val bytes = ByteArray(512)
        val line = StringBuilder()
        try {
            while (readerRunning.get()) {
                val count = input.read(bytes)
                if (count < 0) break
                for (i in 0 until count) {
                    val ch = bytes[i].toInt().toChar()
                    if (ch == '\n' || ch == '\r') {
                        if (line.isNotEmpty()) {
                            emitEvent(line.toString())
                            line.setLength(0)
                        }
                    } else if (line.length < 2048) {
                        line.append(ch)
                    } else {
                        line.setLength(0)
                    }
                }
            }
        } catch (_: IOException) {
            // The final block reports a single disconnect event when appropriate.
        } finally {
            val wasActive = readerRunning.get()
            closeSocket()
            if (wasActive) {
                emitEvent(JSONObject().put("event", "BT_DISCONNECTED").put("reason", "connection closed").toString())
            }
        }
    }

    private fun emitEvent(value: String) {
        mainHandler.post { eventSink?.success(value) }
    }

    private fun closeSocket() {
        readerRunning.set(false)
        val old = socket
        socket = null
        output = null
        try {
            old?.close()
        } catch (_: IOException) {
        }
    }

    override fun onDestroy() {
        stopLocationTracking()
        closeSocket()
        super.onDestroy()
    }
}
