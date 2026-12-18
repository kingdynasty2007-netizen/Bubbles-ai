package com.pocketstrike.pocketstrike

import android.Manifest
import android.content.ContentValues
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.ContactsContract
import android.provider.MediaStore
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import java.io.File
import java.io.FileOutputStream
import java.util.Locale
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.pocketstrike.app/gallery"
    private val SYSTEM_CHANNEL = "com.pocketstrike.app/system"
    private val CONTACTS_PERMISSION_REQUEST = 4102
    private val contactsExecutor = Executors.newSingleThreadExecutor()
    private var contactsPermissionResult: MethodChannel.Result? = null
    private val systemBridge by lazy { SystemBridge(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveImageToGallery" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val fileName = call.argument<String>("fileName") ?: "PocketStrike_${System.currentTimeMillis()}.jpg"

                    if (bytes == null || bytes.isEmpty()) {
                        result.error("INVALID_DATA", "Image bytes cannot be empty", null)
                        return@setMethodCallHandler
                    }

                    try {
                        val savedUri = saveImageToMediaStore(bytes, fileName)
                        if (savedUri != null) {
                            result.success(savedUri)
                        } else {
                            result.error("SAVE_FAILED", "Failed to save image to MediaStore", null)
                        }
                    } catch (e: Exception) {
                        result.error("EXCEPTION", e.localizedMessage ?: "Unknown error", null)
                    }
                }
                "shareImage" -> {
                    val filePath = call.argument<String>("filePath")
                    val text = call.argument<String>("text") ?: "Created with PocketStrike AI"
                    if (filePath != null) {
                        try {
                            val file = File(filePath)
                            if (file.exists()) {
                                val uri = androidx.core.content.FileProvider.getUriForFile(
                                    applicationContext,
                                    "${applicationContext.packageName}.fileprovider",
                                    file
                                )
                                val intent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                                    type = "image/jpeg"
                                    putExtra(android.content.Intent.EXTRA_STREAM, uri)
                                    putExtra(android.content.Intent.EXTRA_TEXT, text)
                                    addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                val chooser = android.content.Intent.createChooser(intent, "Share AI Image via").apply {
                                    addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                applicationContext.startActivity(chooser)
                                result.success(true)
                            } else {
                                result.error("FILE_NOT_FOUND", "File does not exist: $filePath", null)
                            }
                        } catch (e: Exception) {
                            result.error("EXCEPTION", e.localizedMessage ?: "Unknown error", null)
                        }
                    } else {
                        result.error("INVALID_PATH", "File path is null", null)
                    }
                }
                "deleteFromMediaStore" -> {
                    val filePath = call.argument<String>("filePath")
                    val fileName = call.argument<String>("fileName")
                    try {
                        if (filePath != null) {
                            val file = File(filePath)
                            if (file.exists()) {
                                file.delete()
                            }
                        }
                        if (fileName != null) {
                            val resolver = applicationContext.contentResolver
                            val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                            } else {
                                MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                            }
                            val where = "${MediaStore.Images.Media.DISPLAY_NAME} = ?"
                            val args = arrayOf(fileName)
                            resolver.delete(collection, where, args)
                        }
                        if (filePath != null) {
                            MediaScannerConnection.scanFile(
                                applicationContext,
                                arrayOf(filePath),
                                arrayOf("image/jpeg", "image/png"),
                                null
                            )
                        }
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("EXCEPTION", e.localizedMessage ?: "Unknown error", null)
                    }
                }
                "scanFilePath" -> {
                    val filePath = call.argument<String>("filePath")
                    if (filePath != null) {
                        MediaScannerConnection.scanFile(
                            applicationContext,
                            arrayOf(filePath),
                            arrayOf("image/jpeg", "image/png"),
                            null
                        )
                        result.success(true)
                    } else {
                        result.error("INVALID_PATH", "File path is null", null)
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "listApps" -> result.success(listLauncherApps())
                    "openApp" -> {
                        val packageName = call.argument<String>("package")
                        if (packageName.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENT", "Package name is required", null)
                        } else {
                            val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
                            if (launchIntent == null) {
                                result.error("NOT_FOUND", "No launchable app for $packageName", null)
                            } else {
                                launchIntent.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                                try {
                                    startActivity(launchIntent)
                                    result.success(true)
                                } catch (e: Exception) {
                                    result.error("NOT_FOUND", e.localizedMessage ?: "Unable to open app", null)
                                }
                            }
                        }
                    }
                    "findContacts" -> {
                        val query = call.argument<String>("query").orEmpty().trim()
                        if (ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.READ_CONTACTS
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            result.error("PERMISSION_DENIED", "Contacts permission has not been granted", null)
                        } else if (query.isEmpty()) {
                            result.success(emptyList<Map<String, String>>())
                        } else {
                            contactsExecutor.execute {
                                try {
                                    val contacts = searchContacts(query)
                                    runOnUiThread { result.success(contacts) }
                                } catch (e: Exception) {
                                    runOnUiThread {
                                        result.error("CONTACT_LOOKUP_FAILED", e.localizedMessage ?: "Contact lookup failed", null)
                                    }
                                }
                            }
                        }
                    }
                    "requestContactsPermission" -> {
                        if (ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.READ_CONTACTS
                            ) == PackageManager.PERMISSION_GRANTED
                        ) {
                            result.success(true)
                        } else if (contactsPermissionResult != null) {
                            result.error("REQUEST_IN_PROGRESS", "A contacts permission request is already active", null)
                        } else {
                            contactsPermissionResult = result
                            ActivityCompat.requestPermissions(
                                this,
                                arrayOf(Manifest.permission.READ_CONTACTS),
                                CONTACTS_PERMISSION_REQUEST
                            )
                        }
                    }
                    else -> if (!systemBridge.handle(call, result)) result.notImplemented()
                }
            }
    }

    private fun listLauncherApps(): List<Map<String, String>> {
        val launcherIntent = android.content.Intent(android.content.Intent.ACTION_MAIN).addCategory(
            android.content.Intent.CATEGORY_LAUNCHER
        )
        return packageManager.queryIntentActivities(launcherIntent, 0)
            .mapNotNull { resolveInfo ->
                val packageName = resolveInfo.activityInfo?.packageName ?: return@mapNotNull null
                if (packageManager.getLaunchIntentForPackage(packageName) == null) return@mapNotNull null
                mapOf(
                    "label" to resolveInfo.loadLabel(packageManager).toString(),
                    "package" to packageName
                )
            }
            .distinctBy { it["package"] }
            .sortedBy { it["label"]?.lowercase(Locale.ROOT) }
    }

    private fun searchContacts(query: String): List<Map<String, String>> {
        val matches = mutableListOf<Map<String, String>>()
        val seenNumbers = mutableSetOf<String>()
        val selection = "LOWER(${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME}) LIKE ?"
        val selectionArgs = arrayOf("%${query.lowercase(Locale.ROOT)}%")
        val projection = arrayOf(
            ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME,
            ContactsContract.CommonDataKinds.Phone.NUMBER
        )
        contentResolver.query(
            ContactsContract.CommonDataKinds.Phone.CONTENT_URI,
            projection,
            selection,
            selectionArgs,
            "${ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME} ASC"
        )?.use { cursor ->
            val nameIndex = cursor.getColumnIndexOrThrow(ContactsContract.CommonDataKinds.Phone.DISPLAY_NAME)
            val numberIndex = cursor.getColumnIndexOrThrow(ContactsContract.CommonDataKinds.Phone.NUMBER)
            while (cursor.moveToNext() && matches.size < 5) {
                val name = cursor.getString(nameIndex).orEmpty()
                val number = cursor.getString(numberIndex).orEmpty().trim()
                if (number.isNotEmpty() && seenNumbers.add(number)) {
                    matches.add(mapOf("name" to name, "number" to number))
                }
            }
        }
        return matches
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == CONTACTS_PERMISSION_REQUEST) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            contactsPermissionResult?.success(granted)
            contactsPermissionResult = null
        }
    }

    private fun saveImageToMediaStore(bytes: ByteArray, fileName: String): String? {
        val resolver = applicationContext.contentResolver
        val contentValues = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, fileName)
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/PocketStrike")
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }

        val collection = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        } else {
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        }

        val imageUri: Uri? = resolver.insert(collection, contentValues)

        if (imageUri != null) {
            resolver.openOutputStream(imageUri)?.use { outputStream ->
                outputStream.write(bytes)
                outputStream.flush()
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                contentValues.clear()
                contentValues.put(MediaStore.Images.Media.IS_PENDING, 0)
                resolver.update(imageUri, contentValues, null, null)
            }

            return imageUri.toString()
        }

        // Fallback for devices without MediaStore insert access
        val picturesDir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "PocketStrike")
        if (!picturesDir.exists()) {
            picturesDir.mkdirs()
        }
        val destFile = File(picturesDir, fileName)
        FileOutputStream(destFile).use { fos ->
            fos.write(bytes)
            fos.flush()
        }
        MediaScannerConnection.scanFile(
            applicationContext,
            arrayOf(destFile.absolutePath),
            arrayOf("image/jpeg"),
            null
        )
        return destFile.absolutePath
    }
}
