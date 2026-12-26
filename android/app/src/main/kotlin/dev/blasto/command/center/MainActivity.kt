package dev.blasto.command.center

import android.app.*
import android.content.Intent
import android.content.SharedPreferences
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.speech.RecognizerIntent
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import androidx.browser.customtabs.CustomTabsIntent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var bridge: MethodChannel
    private var voice: MethodChannel.Result? = null
    private val main = Handler(Looper.getMainLooper())
    private var tts: TextToSpeech? = null
    private var speaking: MethodChannel.Result? = null
    private var utterance = 0L
    private var known = emptySet<String>()

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        bridge = MethodChannel(engine.dartExecutor.binaryMessenger, "dev.blasto.command.center/native")
        if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf("android.permission.POST_NOTIFICATIONS"), 42)
        bridge.setMethodCallHandler { call, reply ->
            when (call.method) {
                "session" -> reply.success(getSharedPreferences("workspace", MODE_PRIVATE).getString("session", null))
                "carplaySession" -> reply.success(getSharedPreferences("workspace", MODE_PRIVATE).getString("session_carplay", null))
                "coreSession" -> reply.success(workspace().getString("session_core", null))
                "adoptCoreSession" -> save(reply, workspace().edit().putString("session_core", call.arguments as String)
                    .remove("session").remove("session_carplay"))
                "saveCoreSession" -> save(reply, workspace().edit().putString("session_core", call.arguments as String))
                "clearSessions" -> save(reply, workspace().edit()
                    .remove("session_core").remove("session").remove("session_carplay"))
                "themePreference" -> reply.success(workspace().getString("theme_preference", "system"))
                "saveThemePreference" -> save(reply, workspace().edit()
                    .putString("theme_preference", call.arguments as? String ?: "system"))
                "blastoUrl" -> reply.success(workspace().getString("blasto_url", "") ?: "")
                "saveBlastoUrl" -> save(reply, workspace().edit()
                    .putString("blasto_url", call.arguments as? String ?: ""))
                "sharedAccounts" -> reply.success(BlastoAccountsStore.read(this))
                "syncSharedAccounts" -> reply.success(BlastoAccountsSync.sync(this))
                "saveSharedAccounts" -> {
                    val json = call.arguments as? String ?: ""
                    BlastoAccountsStore.write(this, json)
                    BlastoAccountsSync.push(this, BlastoAccountsStore.read(this))
                    reply.success(null)
                }
                "openUrl" -> reply.success(openUrl(call.arguments as? String))
                "openAuthSession" -> reply.success(openAuthSession(call.arguments as? String))
                "isCarplayConnected" -> reply.success(false)
                "speak" -> speak(call.arguments as? String, reply)
                "listen" -> {
                    val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                        .putExtra(RecognizerIntent.EXTRA_LANGUAGE, call.arguments as String)
                    voice = reply
                    try { startActivityForResult(intent, 43) }
                    catch (e: Exception) { voice = null; reply.error("voice", null, null) }
                }
                "attention" -> {
                    val manager = getSystemService(NotificationManager::class.java)
                    if (Build.VERSION.SDK_INT >= 26) {
                        manager.createNotificationChannel(NotificationChannel("urgent", "Command Center Mobile", NotificationManager.IMPORTANCE_HIGH))
                        val ids = mutableSetOf<String>()
                        for (item in call.argument<List<Map<String,Any>>>("items").orEmpty()) {
                            val id = item["id"] as String
                            ids.add(id)
                            if (known.contains(id) || !manager.areNotificationsEnabled()) continue
                            val action = Intent(this, MainActivity::class.java).putExtra("review", id)
                            val open = PendingIntent.getActivity(this, id.hashCode(), action, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                            manager.notify(id, 1, Notification.Builder(this, "urgent")
                                .setSmallIcon(android.R.drawable.ic_dialog_info)
                                .setContentTitle("Command Center Mobile").setContentText(item["title"] as String)
                                .setContentIntent(open).setAutoCancel(true)
                                .addAction(Notification.Action.Builder(null, call.argument<String>("open"), open).build()).build())
                        }
                        for (id in known - ids) manager.cancel(id, 1)
                        known = ids
                    }
                    reply.success(null)
                }
                else -> reply.notImplemented()
            }
        }
    }

    private fun workspace() = getSharedPreferences("workspace", MODE_PRIVATE)

    private fun save(reply: MethodChannel.Result, change: SharedPreferences.Editor) {
        if (change.commit()) reply.success(null) else reply.error("storage", null, null)
    }

    private fun openUrl(value: String?): Boolean {
        val url = Uri.parse(value ?: return false)
        if (url.scheme != "https") return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, url).addCategory(Intent.CATEGORY_BROWSABLE))
            true
        } catch (e: Exception) {
            false
        }
    }

    private fun openAuthSession(value: String?): Boolean {
        val url = Uri.parse(value ?: return false)
        if (url.scheme != "https") return false
        return try {
            CustomTabsIntent.Builder().setShowTitle(true).build().launchUrl(this, url)
            true
        } catch (e: Exception) {
            openUrl(value)
        }
    }

    private fun speak(text: String?, reply: MethodChannel.Result) {
        if (text.isNullOrBlank()) {
            reply.error("voice", null, null)
            return
        }
        if (speaking != null) {
            reply.error("busy", null, null)
            return
        }
        speaking = reply
        val id = (++utterance).toString()
        val engine = tts
        if (engine != null) {
            speakReady(engine, text, id)
            return
        }

        // Even a synchronous initialization failure must run after assignment.
        tts = TextToSpeech(applicationContext) { status ->
            main.post {
                val ready = tts ?: return@post
                if (status != TextToSpeech.SUCCESS ||
                    ready.setOnUtteranceProgressListener(progress) != TextToSpeech.SUCCESS) {
                    ready.shutdown()
                    tts = null
                    finishSpeech(id, false)
                } else {
                    speakReady(ready, text, id)
                }
            }
        }
    }

    private fun speakReady(engine: TextToSpeech, text: String, id: String) {
        if (engine.speak(text, TextToSpeech.QUEUE_FLUSH, null, id) != TextToSpeech.SUCCESS) {
            finishSpeech(id, false)
        }
    }

    private val progress = object : UtteranceProgressListener() {
        override fun onStart(utteranceId: String) {}
        override fun onDone(utteranceId: String) {
            main.post { finishSpeech(utteranceId, true) }
        }
        override fun onError(utteranceId: String) {
            main.post { finishSpeech(utteranceId, false) }
        }
        override fun onStop(utteranceId: String, interrupted: Boolean) {
            main.post { finishSpeech(utteranceId, false) }
        }
    }

    private fun finishSpeech(id: String, success: Boolean) {
        if (id != utterance.toString()) return
        val reply = speaking ?: return
        speaking = null
        if (success) reply.success(null) else reply.error("voice", null, null)
    }

    override fun onDestroy() {
        finishSpeech(utterance.toString(), false)
        tts?.stop()
        tts?.shutdown()
        tts = null
        super.onDestroy()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        intent.getStringExtra("review")?.let { bridge.invokeMethod("notification", it) }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 43) {
            voice?.success(data?.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS)?.firstOrNull())
            voice = null
        }
    }
}
