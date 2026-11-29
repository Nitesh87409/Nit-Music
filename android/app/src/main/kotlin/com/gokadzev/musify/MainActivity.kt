package com.gokadzev.musify

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import androidx.core.view.WindowCompat
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel

class MainActivity : AudioServiceActivity() {
  override fun onCreate(savedInstanceState: Bundle?) {
    // Aligns the Flutter view vertically with the window.
    WindowCompat.setDecorFitsSystemWindows(getWindow(), false)

    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
      // Disable the Android splash screen fade out animation to avoid
      // a flicker before the similar frame is drawn in Flutter.
      splashScreen.setOnExitAnimationListener { splashScreenView -> splashScreenView.remove() }
    }

    super.onCreate(savedInstanceState)
  }

  override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    val appContext = applicationContext
    EventChannel(flutterEngine.dartExecutor.binaryMessenger, VOLUME_CHANNEL)
      .setStreamHandler(
        object : EventChannel.StreamHandler {
          override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
            registerVolumeReceiver(appContext, events)
          }

          override fun onCancel(arguments: Any?) {
            unregisterVolumeReceiver(appContext)
          }
        },
      )
  }

  companion object {
    private const val VOLUME_CHANNEL = "com.musify.app/system_volume"
    private const val VOLUME_CHANGED_ACTION = "android.media.VOLUME_CHANGED_ACTION"
    private const val EXTRA_VOLUME_STREAM_TYPE = "android.media.EXTRA_VOLUME_STREAM_TYPE"

    private var volumeReceiver: BroadcastReceiver? = null
    private var lastEmittedIndex = -1
    private var lastEmittedMax = -1

    private fun registerVolumeReceiver(
      appContext: Context,
      events: EventChannel.EventSink?,
    ) {
      unregisterVolumeReceiver(appContext)
      lastEmittedIndex = -1
      lastEmittedMax = -1
      emitCurrentVolume(appContext, events)

      val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
          if (intent?.action != VOLUME_CHANGED_ACTION) return
          val streamType = intent.getIntExtra(EXTRA_VOLUME_STREAM_TYPE, -1)
          if (streamType == -1 || streamType == AudioManager.STREAM_MUSIC) {
            emitCurrentVolume(appContext, events)
          }
        }
      }

      volumeReceiver = receiver
      val filter = IntentFilter(VOLUME_CHANGED_ACTION)
      if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
        appContext.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
      } else {
        appContext.registerReceiver(receiver, filter)
      }
    }

    private fun emitCurrentVolume(
      appContext: Context,
      events: EventChannel.EventSink?,
    ) {
      val audioManager = appContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        ?: return
      val index = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC)
      val maxIndex = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
      if (index == lastEmittedIndex && maxIndex == lastEmittedMax) return
      lastEmittedIndex = index
      lastEmittedMax = maxIndex
      events?.success(mapOf("index" to index, "maxIndex" to maxIndex))
    }

    private fun unregisterVolumeReceiver(appContext: Context) {
      val existing = volumeReceiver ?: return
      volumeReceiver = null
      try {
        appContext.unregisterReceiver(existing)
      } catch (_: IllegalArgumentException) {
        // Receiver was already unregistered.
      }
    }
  }
}
