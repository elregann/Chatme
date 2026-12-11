package com.elregann.chatme

import android.app.Activity
import android.app.PictureInPictureParams
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.Rational
import android.view.Gravity
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.TextView
import com.cloudwebrtc.webrtc.FlutterWebRTCPlugin
import com.cloudwebrtc.webrtc.utils.EglUtils
import org.webrtc.RendererCommon
import org.webrtc.SurfaceViewRenderer
import org.webrtc.VideoTrack

/**
 * Own task that only shows the remote video of a live call inside Android's
 * PiP window, so the app page the user came from stays full screen behind it.
 */
class PipVideoActivity : Activity() {
    companion object {
        private const val EXTRA_TRACK = "trackId"
        private const val EXTRA_NAME = "name"
        private const val EXTRA_CAMERA = "cameraOn"

        // The plugin of the engine that owns the call. A background engine
        // can replace FlutterWebRTCPlugin.sharedSingleton with an instance
        // that knows no peer connection.
        @Volatile var plugin: FlutterWebRTCPlugin? = null
        @Volatile var current: PipVideoActivity? = null
        @Volatile var requested = false

        fun show(context: Context, trackId: String, name: String, cameraOn: Boolean): Boolean {
            val existing = current
            if (existing != null) {
                existing.update(trackId, name, cameraOn)
                return true
            }
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
            if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) {
                return false
            }
            requested = true
            val intent = Intent(context, PipVideoActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_USER_ACTION)
                .putExtra(EXTRA_TRACK, trackId)
                .putExtra(EXTRA_NAME, name)
                .putExtra(EXTRA_CAMERA, cameraOn)
            return try {
                context.startActivity(intent)
                true
            } catch (_: Exception) {
                requested = false
                false
            }
        }
    }

    private lateinit var renderer: SurfaceViewRenderer
    private lateinit var label: TextView
    private var boundTrack: VideoTrack? = null
    private var enterRequested = false
    private var stopped = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = this

        val root = FrameLayout(this)
        root.setBackgroundColor(Color.BLACK)

        renderer = SurfaceViewRenderer(this)
        renderer.init(EglUtils.getRootEglBaseContext(), null)
        renderer.setScalingType(RendererCommon.ScalingType.SCALE_ASPECT_FILL)
        renderer.setEnableHardwareScaler(true)
        root.addView(
            renderer,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        )

        label = TextView(this)
        label.setTextColor(Color.WHITE)
        label.textSize = 14f
        label.gravity = Gravity.CENTER
        root.addView(
            label,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
        )
        setContentView(root)
        applyIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        applyIntent(intent)
    }

    private fun applyIntent(intent: Intent?) {
        if (intent == null) return
        update(
            intent.getStringExtra(EXTRA_TRACK) ?: "",
            intent.getStringExtra(EXTRA_NAME) ?: "",
            intent.getBooleanExtra(EXTRA_CAMERA, false)
        )
    }

    fun update(trackId: String, name: String, cameraOn: Boolean) {
        boundTrack?.removeSink(renderer)
        boundTrack = null

        if (cameraOn && trackId.isNotEmpty()) {
            val owner = plugin
            val shared = FlutterWebRTCPlugin.sharedSingleton
            val track = (owner ?: shared)?.getRemoteTrack(trackId)
            Log.d(
                "PipVideo",
                "update trackId=$trackId owner=${owner != null} " +
                    "sameAsShared=${owner === shared} " +
                    "track=${track?.javaClass?.simpleName} kind=${track?.kind()}"
            )
            if (track is VideoTrack) {
                track.addSink(renderer)
                boundTrack = track
            }
        } else {
            Log.d("PipVideo", "update skipped trackId=$trackId cameraOn=$cameraOn")
        }

        val showing = boundTrack != null
        renderer.visibility = if (showing) android.view.View.VISIBLE else android.view.View.INVISIBLE
        label.text = if (showing) "" else name
    }

    override fun onResume() {
        super.onResume()
        stopped = false
        if (!enterRequested) {
            enterRequested = true
            if (!enterPip()) finishAndRemoveTask()
        }
    }

    private fun enterPip(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            enterPictureInPictureMode(
                PictureInPictureParams.Builder()
                    .setAspectRatio(Rational(9, 16))
                    .build()
            )
        } catch (_: Exception) {
            false
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (isInPictureInPictureMode || !enterRequested) return
        // Expanding keeps the activity alive, dismissing stops it right away.
        Handler(Looper.getMainLooper()).postDelayed({
            if (!stopped && !isFinishing) expand()
        }, 300)
    }

    private fun expand() {
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra("openCall", true)
        )
        finishAndRemoveTask()
    }

    override fun onStop() {
        super.onStop()
        stopped = true
        if (enterRequested && !isFinishing) finishAndRemoveTask()
    }

    override fun onDestroy() {
        boundTrack?.removeSink(renderer)
        boundTrack = null
        renderer.release()
        if (current === this) current = null
        plugin = null
        requested = false
        MainActivity.refreshPip()
        super.onDestroy()
    }
}
