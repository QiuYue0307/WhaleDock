package com.whaledock

import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.speech.tts.TextToSpeech
import java.util.Locale
import android.system.Os
import java.io.BufferedInputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.util.zip.ZipFile
import java.util.zip.ZipInputStream

class MainActivity : FlutterActivity() {
    private val channelName = "whaledock/native"
    private val main = Handler(Looper.getMainLooper())

    private var pendingNotifyResult: MethodChannel.Result? = null

    // 选图：等待系统选择器回传的一次结果
    private var pendingPickResult: MethodChannel.Result? = null
    private val pickImageRequest = 2001
    private var pendingPickFileResult: MethodChannel.Result? = null
    private val pickFileRequest = 2003

    // 语音输入：系统识别器回传文字
    private var pendingVoiceResult: MethodChannel.Result? = null
    private var pendingDirResult: MethodChannel.Result? = null
    private var dictation: android.speech.SpeechRecognizer? = null
    private var dictationChannel: MethodChannel? = null
    private val dirRequest = 2005
    private var pendingPhotoResult: MethodChannel.Result? = null
    private val photoRequest = 2004
    private var pendingRecordResult: MethodChannel.Result? = null
    private val voiceRequest = 2002
    private val recordRequest = 1002

    // 保存图片：Android 9 及以下没有 RELATIVE_PATH，写公共相册要先拿写存储权限
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveImage: Pair<String, ByteArray>? = null
    private val saveImageRequest = 1004

    // 语音朗读：系统 TTS 引擎（懒创建，第一次朗读时才初始化）
    private var tts: TextToSpeech? = null
    private var ttsReady = false
    private var ttsRate = 0.5f

    companion object {
        @Volatile
        var copiedBytes: Long = 0L

        @Volatile
        var totalBytes: Long = 0L

        @Volatile
        var copiedVia: String = ""
    }

    @Deprecated("Flutter 插件已迁移到 registerForActivityResult，本应用只用系统选择器")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (requestCode == voiceRequest) {
            val pending = pendingVoiceResult
            pendingVoiceResult = null
            if (pending == null) return
            val text = if (resultCode == android.app.Activity.RESULT_OK) {
                data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)
                    ?.firstOrNull()
            } else {
                null
            }
            pending.success(text)
            return
        }
        if (requestCode == dirRequest) {
            val pending = pendingDirResult
            pendingDirResult = null
            if (pending == null) return
            val uri = data?.data
            if (resultCode != android.app.Activity.RESULT_OK || uri == null) {
                pending.success(null)
                return
            }
            try {
                // SAF 目录 uri 转真实路径：只处理主存储，形如 primary:Download/foo
                val docId = android.provider.DocumentsContract.getTreeDocumentId(uri)
                val rel = docId?.substringAfter(':', "") ?: ""
                val root = android.os.Environment.getExternalStorageDirectory().absolutePath
                pending.success(if (rel.isEmpty()) root else "$root/$rel")
            } catch (e: Throwable) {
                pending.error("pickDirectory", e.message, null)
            }
            return
        }
        if (requestCode == photoRequest) {
            val pending = pendingPhotoResult
            pendingPhotoResult = null
            if (pending == null) return
            if (resultCode != android.app.Activity.RESULT_OK) {
                pending.success(null)
                return
            }
            @Suppress("DEPRECATION")
            val bitmap = data?.extras?.get("data") as? android.graphics.Bitmap
            if (bitmap == null) {
                pending.success(null)
                return
            }
            try {
                val bos = java.io.ByteArrayOutputStream()
                bitmap.compress(android.graphics.Bitmap.CompressFormat.JPEG, 92, bos)
                val encoded = android.util.Base64.encodeToString(
                    bos.toByteArray(), android.util.Base64.NO_WRAP
                )
                pending.success(mapOf("mime" to "image/jpeg", "base64" to encoded))
            } catch (e: Throwable) {
                pending.error("takePhoto", e.message, null)
            }
            return
        }
        if (requestCode == pickFileRequest) {
            val pending = pendingPickFileResult
            pendingPickFileResult = null
            if (pending == null) return
            if (resultCode != android.app.Activity.RESULT_OK) {
                pending.success(null)
                return
            }
            val uri = data?.data
            if (uri == null) {
                pending.success(null)
                return
            }
            try {
                val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                if (bytes == null || bytes.isEmpty()) {
                    pending.success(null)
                    return
                }
                // 20MB 上限：再大就不适合走消息体上传
                if (bytes.size > 20 * 1024 * 1024) {
                    pending.error("tooLarge", "文件超过 20MB", null)
                    return
                }
                var name = uri.lastPathSegment ?: "file"
                try {
                    contentResolver.query(uri, null, null, null, null)?.use { c ->
                        val idx = c.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0 && c.moveToFirst()) {
                            name = c.getString(idx) ?: name
                        }
                    }
                } catch (_: Throwable) {
                }
                val encoded = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP)
                pending.success(
                    mapOf(
                        "name" to name,
                        "mime" to (contentResolver.getType(uri) ?: "application/octet-stream"),
                        "base64" to encoded
                    )
                )
            } catch (e: Throwable) {
                pending.error("readFailed", e.message, null)
            }
            return
        }
        if (requestCode == pickImageRequest) {
            val pending = pendingPickResult
            pendingPickResult = null
            if (pending == null) return
            if (resultCode != android.app.Activity.RESULT_OK) {
                pending.success(null)
                return
            }
            val uri = data?.data
            if (uri == null) {
                pending.success(null)
                return
            }
            try {
                val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                if (bytes == null || bytes.isEmpty()) {
                    pending.success(null)
                    return
                }
                // 图片进对话要 base64 编进消息，超过 12MB 的图会让一条消息大到没有意义
                if (bytes.size > 12 * 1024 * 1024) {
                    pending.error("tooLarge", "图片超过 12MB", null)
                    return
                }
                val mime = contentResolver.getType(uri) ?: "image/*"
                val encoded = android.util.Base64.encodeToString(bytes, android.util.Base64.NO_WRAP)
                pending.success(
                    mapOf(
                        "mime" to mime,
                        "base64" to encoded
                    )
                )
            } catch (e: Throwable) {
                pending.error("readFailed", e.message, null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private var petSoundPlayer: android.media.MediaPlayer? = null

    /// 播放挂件音效；文件按需从 flutter_assets 拷出来一次
    private fun playPetSound(name: String) {
        val file = when (name) {
            "approve" -> "approve.wav"
            "ask" -> "ask.wav"
            "cost" -> "cost.wav"
            "task_end" -> "task_end.wav"
            else -> "poke.mp3"
        }
        val dir = java.io.File(filesDir, "pet-sound").apply { mkdirs() }
        val target = java.io.File(dir, file)
        if (!target.exists()) {
            assets.open("flutter_assets/assets/pet/$file").use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            }
        }
        try {
            petSoundPlayer?.release()
            petSoundPlayer = android.media.MediaPlayer().apply {
                setDataSource(target.absolutePath)
                setOnCompletionListener { it.release() }
                prepare()
                start()
            }
        } catch (_: Throwable) {
            petSoundPlayer?.release()
            petSoundPlayer = null
        }
    }

    /// 本应用是否已豁免电池优化（引擎保活的前提）    /// 本应用是否已豁免电池优化（引擎保活的前提）
    private fun isBatteryExempt(): Boolean {
        return try {
            val pm = getSystemService(android.content.Context.POWER_SERVICE) as android.os.PowerManager
            pm.isIgnoringBatteryOptimizations(packageName)
        } catch (_: Throwable) {
            false
        }
    }

    private fun batteryLabel(): String = applicationInfo.loadLabel(packageManager).toString()

    private fun startActivityWithPackage() {
        startActivity(
            android.content.Intent(
                android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                android.net.Uri.parse("package:$packageName")
            )
        )
    }

    /// 懒创建 TTS 引擎；已创建时直接回当前可用状态
    private fun ensureTts(callback: (Boolean) -> Unit) {
        if (tts != null) {
            callback(ttsReady)
            return
        }
        tts = TextToSpeech(applicationContext) { status ->
            ttsReady = status == TextToSpeech.SUCCESS
            if (ttsReady) {
                try {
                    tts?.language = Locale.SIMPLIFIED_CHINESE
                    tts?.setSpeechRate(ttsRate)
                } catch (_: Exception) {
                    // 语言设置失败不致命：系统会用默认语音念，用户仍能听到
                }
            }
            callback(ttsReady)
        }
    }

    private fun emitDictation(type: String, text: String = "", rms: Double = 0.0) {
        try {
            dictationChannel?.invokeMethod(
                "dictationEvent",
                mapOf("type" to type, "text" to text, "rms" to rms)
            )
        } catch (_: Throwable) {
        }
    }

    private fun startDictation(result: MethodChannel.Result) {
        if (checkSelfPermission(android.Manifest.permission.RECORD_AUDIO) !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            result.error("permission", "需要麦克风权限", null)
            return
        }
        if (!android.speech.SpeechRecognizer.isRecognitionAvailable(this)) {
            result.error("unavailable", "系统没有可用的语音识别服务", null)
            return
        }
        runCatching { dictation?.cancel(); dictation?.destroy() }
        val r = android.speech.SpeechRecognizer.createSpeechRecognizer(this)
        dictation = r
        val intent = android.content.Intent(
            android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH
        ).apply {
            putExtra(
                android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
            )
            putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
            putExtra(android.speech.RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
        }
        r.setRecognitionListener(object : android.speech.RecognitionListener {
            override fun onReadyForSpeech(params: android.os.Bundle?) = emitDictation("ready")
            override fun onBeginningOfSpeech() = emitDictation("speaking")
            override fun onRmsChanged(rmsdB: Float) {
                emitDictation("level", rms = rmsdB.toDouble())
            }
            override fun onBufferReceived(buffer: ByteArray?) {}
            override fun onEndOfSpeech() = emitDictation("end")
            override fun onError(error: Int) = emitDictation("error", text = error.toString())
            override fun onResults(results: android.os.Bundle?) {
                val list = results?.getStringArrayList(
                    android.speech.SpeechRecognizer.RESULTS_RECOGNITION
                )
                emitDictation("final", text = list?.firstOrNull() ?: "")
            }
            override fun onPartialResults(partialResults: android.os.Bundle?) {
                val list = partialResults?.getStringArrayList(
                    android.speech.SpeechRecognizer.RESULTS_RECOGNITION
                )
                emitDictation("partial", text = list?.firstOrNull() ?: "")
            }
            override fun onEvent(eventType: Int, params: android.os.Bundle?) {}
        })
        r.startListening(intent)
        result.success(true)
    }

    override fun onDestroy() {
        try {
            tts?.stop()
            tts?.shutdown()
        } catch (_: Exception) {
        }
        tts = null
        ttsReady = false
        super.onDestroy()
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)

        // 分享通道：把文字交给系统分享面板（不需要任何权限）
        MethodChannel(engine.dartExecutor.binaryMessenger, "whaledock/share")
            .setMethodCallHandler { call, result ->
                if (call.method == "text") {
                    val text = call.argument<String>("text") ?: ""
                    if (text.isEmpty()) {
                        result.success(false)
                    } else {
                        try {
                            val send = android.content.Intent(
                                android.content.Intent.ACTION_SEND
                            ).apply {
                                type = "text/plain"
                                putExtra(android.content.Intent.EXTRA_TEXT, text)
                            }
                            startActivity(
                                android.content.Intent.createChooser(send, "分享")
                            )
                            result.success(true)
                        } catch (e: Throwable) {
                            result.error("share", e.message, null)
                        }
                    }
                } else {
                    result.notImplemented()
                }
            }

        // 文件通道：保存图片到相册、写导出包、分享文件
        //
        // 之前这个通道在原生侧完全没注册，Dart 侧 saveImage/writeExport/shareFile
        // 全部 MissingPluginException，又被 catch 吞掉，界面只表现为「保存失败」。
        // 失败一律回 result.error 带原因，Dart 侧记录并以提示展示，不再静默。
        MethodChannel(engine.dartExecutor.binaryMessenger, "whaledock/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "externalDir" -> result.success(externalDirPath())
                    "writeExport" -> {
                        val name = safeFileName(call.argument<String>("name") ?: "")
                        val bytes = decodeBase64(call.argument<String>("base64") ?: "")
                        if (name.isEmpty()) {
                            result.error("writeExport", "导出文件名为空", null)
                        } else if (bytes == null) {
                            result.error("writeExport", "导出内容不是有效的 base64", null)
                        } else {
                            writeExportAsync(name, bytes, result)
                        }
                    }
                    "saveImage" -> {
                        val name = safeFileName(call.argument<String>("name") ?: "")
                        val bytes = decodeBase64(call.argument<String>("base64") ?: "")
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("saveImage", "图片内容为空或不是有效的 base64", null)
                        } else {
                            saveImageToGallery(name, bytes, result)
                        }
                    }
                    "shareFile" -> {
                        // 分享面板由系统决定，startActivity 回话只代表面板已调起
                        shareFile(
                            call.argument<String>("path") ?: "",
                            call.argument<String>("mime") ?: "application/octet-stream",
                            result
                        )
                    }
                    else -> result.notImplemented()
                }
            }

        // 挂件音效：从 assets/pet 取一次拷到缓存，再用 MediaPlayer 播放
        MethodChannel(engine.dartExecutor.binaryMessenger, "whaledock/sound")
            .setMethodCallHandler { call, result ->
                if (call.method == "play") {
                    try {
                        playPetSound(call.argument<String>("name") ?: "poke")
                        result.success(null)
                    } catch (e: Throwable) {
                        result.error("play", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        // 语音输入：交给系统识别器，识别完回传文字；录音权限在点按时才申请
        MethodChannel(engine.dartExecutor.binaryMessenger, "whaledock/pet_overlay")
            .setMethodCallHandler { call, result ->
                if (call.method == "state") {
                    val mood = call.argument<String>("mood") ?: "idle"
                    com.whaledock.PetOverlayService.instance?.setMood(mood)
                    result.success(true)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(engine.dartExecutor.binaryMessenger, "whaledock/voice")
            .setMethodCallHandler { call, result ->
                if (call.method == "dictationStart") {
                    dictationChannel = MethodChannel(
                        engine.dartExecutor.binaryMessenger, "whaledock/voice"
                    )
                    startDictation(result)
                } else if (call.method == "dictationStop") {
                    runCatching { dictation?.stopListening() }
                    result.success(true)
                } else if (call.method == "dictationCancel") {
                    runCatching { dictation?.cancel(); dictation?.destroy() }
                    dictation = null
                    result.success(true)
                } else if (call.method == "recognize") {
                    if (pendingVoiceResult != null) {
                        result.error("busy", "已有一个语音输入在等待结果", null)
                    } else {
                        pendingVoiceResult = result
                        try {
                            val intent = android.content.Intent(
                                android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH
                            ).apply {
                                putExtra(
                                    android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                                    android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM
                                )
                                putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE, "zh-CN")
                                putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, "说出内容")
                            }
                            startActivityForResult(intent, voiceRequest)
                        } catch (e: Throwable) {
                            pendingVoiceResult = null
                            result.error("recognize", "本机没有可用的语音识别器", null)
                        }
                    }
                } else {
                    result.notImplemented()
                }
            }

        // 选图通道：用系统文件选择器（ACTION_OPEN_DOCUMENT），不需要存储权限
        MethodChannel(engine.dartExecutor.binaryMessenger, "whaledock/picker")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "pickDirectory" -> {
                        if (pendingDirResult != null) {
                            result.error("busy", "已有一个目录选择器在等待结果", null)
                        } else {
                            pendingDirResult = result
                            try {
                                startActivityForResult(
                                    android.content.Intent(
                                        android.content.Intent.ACTION_OPEN_DOCUMENT_TREE
                                    ),
                                    dirRequest
                                )
                            } catch (e: Throwable) {
                                pendingDirResult = null
                                result.error("pickDirectory", e.message, null)
                            }
                        }
                    }
                    "takePhoto" -> {
                        if (pendingPhotoResult != null) {
                            result.error("busy", "已有一个相机在等待结果", null)
                        } else {
                            pendingPhotoResult = result
                            try {
                                startActivityForResult(
                                    android.content.Intent(
                                        android.provider.MediaStore.ACTION_IMAGE_CAPTURE
                                    ),
                                    photoRequest
                                )
                            } catch (e: Throwable) {
                                pendingPhotoResult = null
                                result.error("takePhoto", "本机没有可用的相机", null)
                            }
                        }
                    }
                    "pickFile" -> {
                        if (pendingPickFileResult != null) {
                            result.error("busy", "已有一个选择器在等待结果", null)
                        } else {
                            pendingPickFileResult = result
                            try {
                                val intent = android.content.Intent(
                                    android.content.Intent.ACTION_OPEN_DOCUMENT
                                ).apply {
                                    addCategory(android.content.Intent.CATEGORY_OPENABLE)
                                    type = "*/*"
                                }
                                startActivityForResult(intent, pickFileRequest)
                            } catch (e: Throwable) {
                                pendingPickFileResult = null
                                result.error("pickFile", e.message, null)
                            }
                        }
                    }
                    "pickImage" -> {
                        if (pendingPickResult != null) {
                            result.error("busy", "已有一个选择器在等待结果", null)
                        } else {
                            pendingPickResult = result
                            try {
                                val intent = android.content.Intent(
                                    android.content.Intent.ACTION_OPEN_DOCUMENT
                                ).apply {
                                    addCategory(android.content.Intent.CATEGORY_OPENABLE)
                                    type = "image/*"
                                }
                                startActivityForResult(intent, pickImageRequest)
                            } catch (e: Throwable) {
                                pendingPickResult = null
                                result.error("pickImage", e.message, null)
                            }
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // 语音朗读通道
        //
        // 不用 flutter_tts：它 4.2.5 的 Android 端用 Kotlin 2.2 元数据编译，
        // 本项目模板的 Kotlin 版本较旧，构建时会直接报 incompatible metadata。
        // 原生通道零依赖，与传感器通道同理。
        MethodChannel(engine.dartExecutor.binaryMessenger, "whaledock/tts")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "init" -> ensureTts { ok -> result.success(ok) }
                    "speak" -> {
                        val text = (call.argument<String>("text") ?: "").trim()
                        val rate = (call.argument<Double>("rate") ?: 0.5).toFloat()
                        ttsRate = rate.coerceIn(0.2f, 1.0f)
                        if (text.isEmpty()) {
                            result.success(false)
                        } else {
                            ensureTts { ok ->
                                if (!ok) {
                                    result.success(false)
                                } else {
                                    val engineTts = tts
                                    if (engineTts == null) {
                                        result.success(false)
                                    } else {
                                        engineTts.setSpeechRate(ttsRate)
                                        val id = "wd-" + System.currentTimeMillis()
                                        engineTts.speak(text, TextToSpeech.QUEUE_FLUSH, null, id)
                                        result.success(true)
                                    }
                                }
                            }
                        }
                    }
                    "stop" -> {
                        tts?.stop()
                        result.success(true)
                    }
                    "setRate" -> {
                        ttsRate = ((call.argument<Double>("rate") ?: 0.5).toFloat())
                            .coerceIn(0.2f, 1.0f)
                        tts?.setSpeechRate(ttsRate)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        // 传感器事件流：陀螺仪 + 加速度计，供余额卡片的海面姿态与彩蛋触发用。
        // 用 EventChannel 而不是 pub 插件：插件版 sensors_plus 7.x 的 Gradle 脚本
        // 与当前 Flutter 3.24 不兼容，原生通道零依赖、行为稳定
        EventChannel(engine.dartExecutor.binaryMessenger, "whaledock/sensors")
            .setStreamHandler(object : EventChannel.StreamHandler {
                private var listener: SensorEventListener? = null
                private var sm: SensorManager? = null

                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    val manager = getSystemService(android.content.Context.SENSOR_SERVICE) as? SensorManager ?: return
                    sm = manager
                    val l = object : SensorEventListener {
                        override fun onSensorChanged(event: SensorEvent) {
                            val type = when (event.sensor.type) {
                                Sensor.TYPE_GYROSCOPE -> "gyro"
                                Sensor.TYPE_ACCELEROMETER -> "accel"
                                else -> return
                            }
                            events?.success(
                                mapOf(
                                    "type" to type,
                                    "x" to event.values[0].toDouble(),
                                    "y" to event.values[1].toDouble(),
                                    "z" to event.values[2].toDouble(),
                                    "t" to event.timestamp,
                                )
                            )
                        }

                        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
                    }
                    listener = l
                    manager.getDefaultSensor(Sensor.TYPE_GYROSCOPE)
                        ?.let { manager.registerListener(l, it, SensorManager.SENSOR_DELAY_GAME) }
                    manager.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
                        ?.let { manager.registerListener(l, it, SensorManager.SENSOR_DELAY_GAME) }
                }

                override fun onCancel(arguments: Any?) {
                    val l = listener ?: return
                    sm?.unregisterListener(l)
                    listener = null
                    sm = null
                }
            })

        // 权限与通知：通知权限、应用设置入口、任务完成通知
        MethodChannel(engine.dartExecutor.binaryMessenger, "whaledock/perm")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "notifyGranted" -> result.success(hasNotifyPermission())
                    "requestNotify" -> {
                        // 不再立刻 success：授权弹窗还没被用户点，Dart 侧 await 完再查
                        // 必然读到旧值，会把人甩去系统设置页。这里挂起，等
                        // onRequestPermissionsResult 回传真实结果。
                        if (android.os.Build.VERSION.SDK_INT >= 33 &&
                            !hasNotifyPermission()
                        ) {
                            pendingNotifyResult = result
                            requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 1001)
                        } else {
                            result.success(hasNotifyPermission())
                        }
                    }
                    "openAppSettings" -> {
                        try {
                            startActivity(
                                android.content.Intent(
                                    android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                    android.net.Uri.parse("package:$packageName")
                                )
                            )
                            result.success(null)
                        } catch (e: Throwable) {
                            result.error("openAppSettings", e.message, null)
                        }
                    }
                    "openBatterySettings" -> {
                        // 先请求「本应用」的电池优化豁免（系统会弹一个只针对鲸坞的确认框），
                        // 打不开再退到电池优化列表，最后退到应用详情页。
                        // 只跳列表的话用户还得自己找鲸坞，等于没帮上忙。
                        val label = batteryLabel()
                        val tries = listOf(
                            android.content.Intent(
                                android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                android.net.Uri.parse("package:$packageName")
                            ) to label,
                            android.content.Intent(
                                android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
                            ) to "",
                            android.content.Intent(
                                android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                android.net.Uri.parse("package:$packageName")
                            ) to ""
                        )
                        var lastError: Throwable? = null
                        var opened = false
                        for ((intent, hint) in tries) {
                            try {
                                if (hint.isNotEmpty()) {
                                    intent.putExtra("extra_package_name", hint)
                                }
                                startActivity(intent)
                                opened = true
                                break
                            } catch (e: Throwable) {
                                lastError = e
                            }
                        }
                        if (opened) result.success(null)
                        else result.error("openBatterySettings", lastError?.message, null)
                    }
                    "batteryExempt" -> result.success(isBatteryExempt())
                    "openNotificationSettings" -> {
                        try {
                            val intent = android.content.Intent(
                                android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS
                            ).putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName)
                            startActivity(intent)
                            result.success(null)
                        } catch (e: Throwable) {
                            try {
                                startActivityWithPackage()
                                result.success(null)
                            } catch (e2: Throwable) {
                                result.error("openNotificationSettings", e2.message, null)
                            }
                        }
                    }
                    "overlayGranted" -> result.success(android.provider.Settings.canDrawOverlays(this))
                    "requestOverlay" -> {
                        try {
                            startActivity(
                                android.content.Intent(
                                    android.provider.Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                    android.net.Uri.parse("package:$packageName")
                                )
                            )
                            result.success(null)
                        } catch (e: Throwable) {
                            try {
                                startActivityWithPackage()
                                result.success(null)
                            } catch (e2: Throwable) {
                                result.error("requestOverlay", e2.message, null)
                            }
                        }
                    }
                    "recordAudioGranted" -> result.success(
                        android.content.pm.PackageManager.PERMISSION_GRANTED ==
                            checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)
                    )
                    "requestRecordAudio" -> {
                        if (android.content.pm.PackageManager.PERMISSION_GRANTED ==
                            checkSelfPermission(android.Manifest.permission.RECORD_AUDIO)
                        ) {
                            result.success(true)
                        } else {
                            pendingRecordResult = result
                            requestPermissions(
                                arrayOf(android.Manifest.permission.RECORD_AUDIO),
                                recordRequest
                            )
                        }
                    }
                    "accessibilityReady" -> result.success(
                        com.whaledock.PhoneControlService.isReady()
                    )
                    "openAccessibilitySettings" -> {
                        try {
                            startActivity(
                                android.content.Intent(
                                    android.provider.Settings.ACTION_ACCESSIBILITY_SETTINGS
                                )
                            )
                            result.success(null)
                        } catch (e: Throwable) {
                            result.error("openAccessibilitySettings", e.message, null)
                        }
                    }
                    "openStorageSettings" -> {
                        // 文件访问：应用自己的产出写在外部私有目录，相册走 MediaStore，
                        // 不需要存储权限。这里打开应用详情页（带存储占用），打不开再退系统存储设置
                        try {
                            startActivityWithPackage()
                            result.success(null)
                        } catch (e: Throwable) {
                            try {
                                startActivity(
                                    android.content.Intent(
                                        android.provider.Settings.ACTION_INTERNAL_STORAGE_SETTINGS
                                    )
                                )
                                result.success(null)
                            } catch (e2: Throwable) {
                                result.error(
                                    "openStorageSettings",
                                    e2.message ?: e2.toString(),
                                    null
                                )
                            }
                        }
                    }
                    "phoneScreen" -> {
                        val svc = com.whaledock.PhoneControlService.instance
                        result.success(svc?.describeScreen() ?: "无障碍服务未开启")
                    }
                    "phoneTap" -> {
                        val svc = com.whaledock.PhoneControlService.instance
                        val x = call.argument<Double>("x")?.toFloat() ?: 0f
                        val y = call.argument<Double>("y")?.toFloat() ?: 0f
                        result.success(svc?.tapAt(x, y) ?: false)
                    }
                    "phoneSwipe" -> {
                        val svc = com.whaledock.PhoneControlService.instance
                        val x1 = call.argument<Double>("x1")?.toFloat() ?: 0f
                        val y1 = call.argument<Double>("y1")?.toFloat() ?: 0f
                        val x2 = call.argument<Double>("x2")?.toFloat() ?: 0f
                        val y2 = call.argument<Double>("y2")?.toFloat() ?: 0f
                        result.success(svc?.swipe(x1, y1, x2, y2) ?: false)
                    }
                    "phoneGlobal" -> {
                        val svc = com.whaledock.PhoneControlService.instance
                        val action = call.argument<String>("action") ?: "back"
                        val code = when (action) {
                            "home" -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_HOME
                            "recents" -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_RECENTS
                            else -> android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_BACK
                        }
                        result.success(svc?.global(code) ?: false)
                    }
                    "phoneType" -> {
                        val svc = com.whaledock.PhoneControlService.instance
                        val text = call.argument<String>("text") ?: ""
                        result.success(svc?.typeText(text) ?: false)
                    }
                    "overlayStart" -> {
                        if (!android.provider.Settings.canDrawOverlays(this)) {
                            result.success(false)
                        } else {
                            com.whaledock.PetOverlayService.start(this)
                            result.success(true)
                        }
                    }
                    "overlayStop" -> {
                        com.whaledock.PetOverlayService.stop(this)
                        result.success(null)
                    }
                    "engineStart" -> {
                        // 引擎归前台 Service（独立进程）所有；App 只负责叫它起来。
                        // Android 12+ 在后台起前台服务会被拒，失败时把原因回给 Dart，
                        // 否则界面只会看到 40 秒超时
                        try {
                            com.whaledock.DshEngineService.start(this)
                            result.success(null)
                        } catch (e: Throwable) {
                            android.util.Log.w("whaledock", "启动引擎服务失败", e)
                            result.error("engineStart", e.message ?: e.toString(), null)
                        }
                    }
                    "engineStop" -> {
                        try {
                            com.whaledock.DshEngineService.stop(this)
                            result.success(null)
                        } catch (e: Throwable) {
                            result.error("engineStop", e.message ?: e.toString(), null)
                        }
                    }
                    "startWork" -> {
                        val title = call.argument<String>("title") ?: "鲸坞正在工作"
                        val err = startForegroundWork(title)
                        if (err != null) result.error("startWork", err, null)
                        else result.success(null)
                    }
                    "stopWork" -> {
                        stopForegroundWork()
                        result.success(null)
                    }
                    "moveToBack" -> {
                        moveTaskToBack(true)
                        result.success(null)
                    }
                    "notify" -> {
                        val title = call.argument<String>("title") ?: "鲸坞"
                        val body = call.argument<String>("body") ?: ""
                        postNotification(title, body)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(engine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "nativeLibDir" -> result.success(applicationInfo.nativeLibraryDir)
                    "sdkInt" -> result.success(android.os.Build.VERSION.SDK_INT)
                    "targetSdk" -> result.success(applicationInfo.targetSdkVersion)
                    "filesDir" -> result.success(filesDir.absolutePath)
                    "externalFilesDir" ->
                        result.success(getExternalFilesDir(null)?.absolutePath ?: filesDir.absolutePath)

                    // 查询应用私有目录剩余空间，首次解压前需要预留
                    // 打开系统的电池优化设置：引导用户关闭对鲸坞的省电限制，
                    // 否则后台引擎会被系统杀掉（与「后台保活」指引配套）
                    "openBatterySettings" -> {
                        try {
                            startActivity(
                                android.content.Intent(
                                    android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS
                                )
                            )
                            result.success(true)
                        } catch (e: Throwable) {
                            try {
                                startActivity(
                                    android.content.Intent(
                                        android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                        android.net.Uri.parse("package:$packageName")
                                    )
                                )
                                result.success(true)
                            } catch (e2: Throwable) {
                                result.error("openBatterySettings", e2.message ?: e2.toString(), null)
                            }
                        }
                    }

                    "freeBytes" -> {
                        try {
                            val stat = android.os.StatFs(filesDir.absolutePath)
                            result.success(stat.availableBytes)
                        } catch (e: Throwable) {
                            result.error("freeBytes", e.message ?: e.toString(), null)
                        }
                    }

                    // 将随包分发的根文件系统复制到应用目录，采用流式复制以避免占用内存
                    "copyAsset" -> {
                        val name = call.argument<String>("name") ?: "rootfs.tar.xz"
                        val dest = call.argument<String>("dest") ?: ""
                        val total = call.argument<Number>("total")?.toLong() ?: 0L
                        copyAssetAsync(name, dest, total, result)
                    }

                    // 判断指定打包资源是否存在
                    // 仅查询原生 assets，不扫描 APK：遍历 86MB 压缩包会阻塞主线程
                    "hasAsset" -> {
                        val name = call.argument<String>("name") ?: ""
                        var found = false
                        for (candidate in listOf(name, "assets/$name")) {
                            try {
                                assets.open(candidate).close()
                                found = true
                                break
                            } catch (_: Throwable) {
                            }
                        }
                        result.success(found)
                    }

                    // 复制进度（单位：字节），供 Dart 侧轮询
                    "copyProgress" -> result.success(
                        mapOf(
                            "copied" to copiedBytes,
                            "total" to totalBytes,
                            "via" to copiedVia,
                        )
                    )

                    // 诊断用：返回 APK 内可见的相关条目
                    "listRootfsAssets" -> result.success(describeRootfsSources())

                    // 改权限：zip 里没有可靠的 unix 权限位，解压后按清单补
                    "chmodPath" -> {
                        val path = call.argument<String>("path") ?: ""
                        val mode = call.argument<Number>("mode")?.toInt() ?: 0
                        try {
                            Os.chmod(path, mode)
                            result.success(true)
                        } catch (e: Throwable) {
                            result.error("chmodPath", e.message ?: e.toString(), null)
                        }
                    }

                    // 解压 zip 资源到指定目录
                    // 为什么不用 tar：bootstrap 的 zip 里就装着 tar 本身，解压器不能依赖它；
                    // zip 也不带可靠的 unix 权限位，所以权限与软链由 Dart 侧按清单补
                    "unzipAsset" -> {
                        val name = call.argument<String>("name") ?: ""
                        val dest = call.argument<String>("dest") ?: ""
                        Thread {
                            try {
                                val entries = unzipAssetTo(name, dest)
                                main.post { result.success(entries) }
                            } catch (e: Throwable) {
                                main.post { result.error("unzipAsset", e.message ?: e.toString(), null) }
                            }
                        }.start()
                    }

                    else -> result.notImplemented()
                }
            }
    }

    // ---- 文件通道 ----
    //
    // 三个入口都返回结果或带原因的错误，不做静默失败：
    // - saveImage：Android 10+ 走 MediaStore 的 RELATIVE_PATH 写 Pictures/WhaleDock，
    //   10 以下写公共相册目录并申请写存储权限
    // - writeExport：写应用外部目录 exports/，分享时由 FileProvider 授权
    // - shareFile：FileProvider + ACTION_SEND，不需要任何存储权限

    private fun externalDirPath(): String =
        getExternalFilesDir(null)?.absolutePath ?: filesDir.absolutePath

    /// 只留文件名，去掉路径与非法字符：导出名由 Dart 生成，但调用方可能传任意串
    private fun safeFileName(raw: String): String {
        val base = raw.substringAfterLast('/').substringAfterLast('\\').trim()
        val cleaned = base.replace(Regex("[\\\\/:*?\"<>|\\u0000]"), "_")
        return cleaned.take(120)
    }

    private fun decodeBase64(raw: String): ByteArray? {
        if (raw.isEmpty()) return null
        return try {
            android.util.Base64.decode(raw, android.util.Base64.DEFAULT)
        } catch (_: Throwable) {
            null
        }
    }

    private fun mimeOf(name: String): String = when {
        name.endsWith(".png", true) -> "image/png"
        name.endsWith(".jpg", true) || name.endsWith(".jpeg", true) -> "image/jpeg"
        name.endsWith(".webp", true) -> "image/webp"
        name.endsWith(".gif", true) -> "image/gif"
        name.endsWith(".zip", true) -> "application/zip"
        else -> "application/octet-stream"
    }

    /// 文件名缺后缀时补一个，MediaStore 与分享面板都靠它判断类型
    private fun namedFile(name: String): String {
        if (name.isEmpty()) return "whaledock-${System.currentTimeMillis()}.png"
        return if (name.contains('.')) name else "$name.png"
    }

    private fun writeExportAsync(
        name: String,
        bytes: ByteArray,
        result: MethodChannel.Result,
    ) {
        // 导出包可能有几 MB，落盘放到工作线程，避免卡住主线程
        Thread {
            try {
                val root = File(getExternalFilesDir(null) ?: filesDir, "exports")
                if (!root.isDirectory && !root.mkdirs()) {
                    throw java.io.IOException("无法创建导出目录 ${root.absolutePath}")
                }
                val out = File(root, name)
                out.outputStream().use { stream ->
                    stream.write(bytes)
                    stream.flush()
                }
                main.post { result.success(out.absolutePath) }
            } catch (e: Throwable) {
                main.post { result.error("writeExport", e.message ?: e.toString(), null) }
            }
        }.start()
    }

    private fun saveImageToGallery(
        name: String,
        bytes: ByteArray,
        result: MethodChannel.Result,
    ) {
        val fileName = namedFile(name)
        if (android.os.Build.VERSION.SDK_INT >= 29) {
            try {
                result.success(insertImageViaMediaStore(fileName, bytes))
            } catch (e: Throwable) {
                result.error("saveImage", e.message ?: e.toString(), null)
            }
            return
        }
        // Android 9 及以下：公共相册没有 RELATIVE_PATH，只能直写外部存储，需要权限
        val granted = checkSelfPermission(
            android.Manifest.permission.WRITE_EXTERNAL_STORAGE
        ) == android.content.pm.PackageManager.PERMISSION_GRANTED
        if (!granted) {
            if (pendingSaveResult != null) {
                result.error("saveImage", "已有一个保存请求在等待权限", null)
                return
            }
            pendingSaveResult = result
            pendingSaveImage = fileName to bytes
            requestPermissions(
                arrayOf(android.Manifest.permission.WRITE_EXTERNAL_STORAGE),
                saveImageRequest
            )
            return
        }
        try {
            result.success(saveImageToPublicPictures(fileName, bytes))
        } catch (e: Throwable) {
            result.error("saveImage", e.message ?: e.toString(), null)
        }
    }

    private fun insertImageViaMediaStore(fileName: String, bytes: ByteArray): String {
        val resolver = contentResolver
        val values = android.content.ContentValues().apply {
            put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(android.provider.MediaStore.MediaColumns.MIME_TYPE, mimeOf(fileName))
            put(
                android.provider.MediaStore.MediaColumns.RELATIVE_PATH,
                android.os.Environment.DIRECTORY_PICTURES + "/WhaleDock"
            )
            put(android.provider.MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(
            android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            values
        ) ?: throw java.io.IOException("系统相册拒绝创建文件")
        try {
            resolver.openOutputStream(uri)?.use { stream ->
                stream.write(bytes)
                stream.flush()
            } ?: throw java.io.IOException("无法打开相册文件流")
            values.clear()
            val done = android.content.ContentValues()
            done.put(android.provider.MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(uri, done, null, null)
            return uri.toString()
        } catch (e: Throwable) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
    }

    private fun saveImageToPublicPictures(fileName: String, bytes: ByteArray): String {
        @Suppress("DEPRECATION")
        val pictures = android.os.Environment.getExternalStoragePublicDirectory(
            android.os.Environment.DIRECTORY_PICTURES
        )
        val root = File(pictures, "WhaleDock")
        if (!root.isDirectory && !root.mkdirs()) {
            throw java.io.IOException("无法创建相册目录 ${root.absolutePath}")
        }
        val out = File(root, fileName)
        out.outputStream().use { stream ->
            stream.write(bytes)
            stream.flush()
        }
        // 通知媒体库扫描，否则相册里要等重启才看得到
        android.media.MediaScannerConnection.scanFile(
            this,
            arrayOf(out.absolutePath),
            arrayOf(mimeOf(fileName)),
            null
        )
        return out.absolutePath
    }

    private fun shareFile(path: String, mime: String, result: MethodChannel.Result) {
        if (path.isEmpty()) {
            result.error("shareFile", "没有要分享的文件路径", null)
            return
        }
        val file = File(path)
        if (!file.exists()) {
            result.error("shareFile", "要分享的文件不存在：$path", null)
            return
        }
        try {
            val uri = androidx.core.content.FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                file
            )
            val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
                type = mime.ifEmpty { "application/octet-stream" }
                putExtra(android.content.Intent.EXTRA_STREAM, uri)
                addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(android.content.Intent.createChooser(send, "分享"))
            result.success(true)
        } catch (e: Throwable) {
            result.error("shareFile", e.message ?: e.toString(), null)
        }
    }

    /// 判定压缩包是否可获取；无法获取时返回已发现的候选名称
    private fun describeRootfsSources(): Map<String, Any> {
        val assetNames = mutableListOf<String>()
        try {
            val top = assets.list("") ?: arrayOf()
            for (n in top) {
                if (n.contains("rootfs", true) || n == "flutter_assets") {
                    assetNames.add("assets/$n")
                }
            }
            for (dir in listOf("", "flutter_assets", "flutter_assets/assets",
                    "flutter_assets/assets/rootfs", "assets", "rootfs")) {
                try {
                    for (n in assets.list(dir) ?: arrayOf()) {
                        if (n.contains("rootfs", true) || n.endsWith(".tar.xz")) {
                            assetNames.add("assets/" + (if (dir.isEmpty()) "" else "$dir/") + n)
                        }
                    }
                } catch (_: Throwable) {
                }
            }
        } catch (_: Throwable) {
        }

        val zipNames = mutableListOf<String>()
        try {
            ZipFile(applicationInfo.sourceDir).use { zip ->
                val e = zip.entries()
                while (e.hasMoreElements()) {
                    val name = e.nextElement().name
                    if (name.endsWith("rootfs.tar.xz") || name.endsWith(".tar.xz")) {
                        zipNames.add(name)
                    }
                }
            }
        } catch (_: Throwable) {
        }

        return mapOf(
            "assetCandidates" to assetNames.distinct(),
            "zipEntries" to zipNames,
            "apk" to applicationInfo.sourceDir,
        )
    }

    /// 查找顺序：原生 assets → APK 内的 zip 条目
    private fun openAsset(assetName: String): Pair<InputStream, String>? {
        val candidates = listOf(assetName, "assets/$assetName")
        for (name in candidates) {
            try {
                return assets.open(name) to "assets:$name"
            } catch (_: Throwable) {
            }
        }
        try {
            val zip = ZipFile(applicationInfo.sourceDir)
            val e = zip.entries()
            while (e.hasMoreElements()) {
                val entry = e.nextElement()
                if (entry.name.endsWith(assetName)) {
                    return zip.getInputStream(entry) to "apk:${entry.name}"
                }
            }
            zip.close()
        } catch (_: Throwable) {
        }
        return null
    }

    private fun copyAssetAsync(
        assetName: String,
        dest: String,
        total: Long,
        result: MethodChannel.Result,
    ) {
        Thread {
            try {
                copiedBytes = 0L
                totalBytes = total
                copiedVia = ""
                val outFile = File(dest)
                outFile.parentFile?.mkdirs()
                val src = openAsset(assetName) ?: run {
                    copiedVia = ""
                    main.post {
                        result.error("copyAsset", "APK 里找不到 $assetName", null)
                    }
                    return@Thread
                }
                copiedVia = src.second
                val buf = ByteArray(1 shl 20)
                src.first.use { input ->
                    outFile.outputStream().use { out ->
                        while (true) {
                            val n = input.read(buf)
                            if (n <= 0) break
                            out.write(buf, 0, n)
                            copiedBytes += n.toLong()
                        }
                        out.flush()
                    }
                }
                if (totalBytes <= 0L) totalBytes = copiedBytes
                main.post { result.success(copiedBytes) }
            } catch (e: Throwable) {
                main.post { result.error("copyAsset", e.message ?: e.toString(), null) }
            }
        }.start()
    }

    /// 任务运行期间起一个前台服务：系统不会因为切后台就冻结进程，
    /// 通知栏也会有一条「正在工作」，这是 Android 对长任务的硬要求
    private fun startForegroundWork(title: String): String? {
        return try {
            val i = android.content.Intent(this, WorkService::class.java)
            i.putExtra("title", title)
            if (android.os.Build.VERSION.SDK_INT >= 26) {
                startForegroundService(i)
            } else {
                startService(i)
            }
            null
        } catch (e: Throwable) {
            // 后台起前台服务在 Android 12+ 会被拒（ForegroundServiceStartNotAllowed），
            // 之前静默吞掉，用户只看到「没有通知」；这里把原因回给 Dart
            android.util.Log.w("whaledock", "startForegroundService 失败", e)
            e.message ?: e.toString()
        }
    }

    private fun stopForegroundWork() {
        try {
            stopService(android.content.Intent(this, WorkService::class.java))
        } catch (_: Throwable) {
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        if (requestCode == recordRequest) {
            val pending = pendingRecordResult
            pendingRecordResult = null
            pending?.success(grantResults.isNotEmpty() &&
                grantResults[0] == android.content.pm.PackageManager.PERMISSION_GRANTED)
            return
        }
        if (requestCode == saveImageRequest) {
            val pending = pendingSaveResult
            val data = pendingSaveImage
            pendingSaveResult = null
            pendingSaveImage = null
            if (pending == null || data == null) return
            val allowed = grantResults.isNotEmpty() &&
                grantResults[0] == android.content.pm.PackageManager.PERMISSION_GRANTED
            if (!allowed) {
                pending.error("saveImage", "没有写入相册的权限，请到系统设置里允许存储权限", null)
                return
            }
            try {
                pending.success(saveImageToPublicPictures(data.first, data.second))
            } catch (e: Throwable) {
                pending.error("saveImage", e.message ?: e.toString(), null)
            }
            return
        }
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 1001) {
            pendingNotifyResult?.success(hasNotifyPermission())
            pendingNotifyResult = null
        }
    }

    private fun hasNotifyPermission(): Boolean {
        val nm = getSystemService(android.content.Context.NOTIFICATION_SERVICE)
            as android.app.NotificationManager
        // 权限只是第一道；用户在系统里整体关掉通知、或单独关掉渠道，同样收不到
        if (!nm.areNotificationsEnabled()) return false
        if (android.os.Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission("android.permission.POST_NOTIFICATIONS") !=
            android.content.pm.PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        if (android.os.Build.VERSION.SDK_INT >= 26) {
            val ch = nm.getNotificationChannel("whaledock_done")
            if (ch != null && ch.importance == android.app.NotificationManager.IMPORTANCE_NONE) {
                return false
            }
        }
        return true
    }

    /// 任务完成通知：渠道 id 固定，重复发不会堆一堆渠道
    private fun postNotification(title: String, body: String) {
        try {
            val nm = getSystemService(android.content.Context.NOTIFICATION_SERVICE)
                as android.app.NotificationManager
            if (android.os.Build.VERSION.SDK_INT >= 26) {
                val ch = android.app.NotificationChannel(
                    "whaledock_done",
                    "任务完成",
                    android.app.NotificationManager.IMPORTANCE_DEFAULT
                )
                ch.description = "鲸坞里的任务完成后提示"
                nm.createNotificationChannel(ch)
            }
            val intent = android.content.Intent(this, MainActivity::class.java)
            val pi = android.app.PendingIntent.getActivity(
                this, 0, intent,
                android.app.PendingIntent.FLAG_UPDATE_CURRENT or
                    android.app.PendingIntent.FLAG_IMMUTABLE
            )
            val n = android.app.Notification.Builder(this, "whaledock_done")
                .setContentTitle(title)
                .setContentText(body)
                // 专用小图标：自适应应用图标当通知小图标在部分 ROM 上会显示成白块
                .setSmallIcon(android.R.drawable.stat_sys_download)
                .setContentIntent(pi)
                .setAutoCancel(true)
                .build()
            nm.notify(2001, n)
        } catch (_: Throwable) {
        }
    }

    /// 把 assets 里的 zip 解到 dest，返回解出的条目数
    private fun unzipAssetTo(name: String, dest: String): Int {
        val root = File(dest)
        root.mkdirs()
        var count = 0
        assets.open(name).use { input ->
            ZipInputStream(BufferedInputStream(input, 1 shl 16)).use { zis ->
                val buf = ByteArray(1 shl 16)
                var entry = zis.nextEntry
                while (entry != null) {
                    val target = File(root, entry.name)
                    // 防目录穿越：条目名不允许跑出 dest
                    if (!target.canonicalPath.startsWith(root.canonicalPath)) {
                        entry = zis.nextEntry
                        continue
                    }
                    if (entry.isDirectory) {
                        target.mkdirs()
                    } else {
                        target.parentFile?.mkdirs()
                        FileOutputStream(target).use { fos ->
                            var n = zis.read(buf)
                            while (n > 0) {
                                fos.write(buf, 0, n)
                                n = zis.read(buf)
                            }
                        }
                        count++
                    }
                    if (count % 500 == 0) copiedBytes = count.toLong()
                    entry = zis.nextEntry
                }
            }
        }
        return count
    }
}
