package com.elregann.chatme

import android.app.Activity
import android.app.ActivityOptions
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
            // Main must stop auto entering PiP before the new task starts,
            // otherwise Android 12 can shrink the main activity as well.
            requested = true
            MainActivity.refreshPip()
            val intent = Intent(context, PipVideoActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_USER_ACTION)
                .putExtra(EXTRA_TRACK, trackId)
                .putExtra(EXTRA_NAME, name)
                .putExtra(EXTRA_CAMERA, cameraOn)
            val noAnimation = ActivityOptions.makeCustomAnimation(context, 0, 0).toBundle()
            return try {
                context.startActivity(intent, noAnimation)
                true
            } catch (_: Exception) {
                requested = false
                MainActivity.refreshPip()
                false
            }
        }
    }

    private lateinit var root: FrameLayout
    private lateinit var renderer: SurfaceViewRenderer
    private lateinit var label: TextView
    private var boundTrack: VideoTrack? = null
    private var enterRequested = false
    private var stopped = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        current = this

        root = FrameLayout(this)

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
            val owner = plugin ?: FlutterWebRTCPlugin.sharedSingleton
            val track = owner?.getRemoteTrack(trackId)
            if (track is VideoTrack) {
                track.addSink(renderer)
                boundTrack = track
            }
        }

        val showing = boundTrack != null
        renderer.visibility = if (showing) android.view.View.VISIBLE else android.view.View.INVISIBLE
        label.text = if (showing) "" else name
        // Transparent keeps the page underneath visible instead of a dark screen.
        root.setBackgroundColor(if (showing) Color.TRANSPARENT else Color.BLACK)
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
        // Cover the window at once so the system expand animation, which differs
        // per device, ends on a dark screen before the short handoff delay.
        coverForExpand()
        Handler(Looper.getMainLooper()).postDelayed({
            if (!stopped && !isFinishing) expand()
        }, 50)
    }

    private fun coverColor(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            getColor(android.R.color.system_neutral1_900)
        } else {
            Color.parseColor("#1C1C1E")
        }

    private fun coverForExpand() {
        renderer.visibility = android.view.View.INVISIBLE
        label.text = ""
        root.setBackgroundColor(coverColor())
    }

    private fun expand() {
        // No window animation: the video is already full screen in this task and
        // the Flutter side reveals the call controls without a route transition.
        val noAnimation = ActivityOptions.makeCustomAnimation(this, 0, 0).toBundle()
        startActivity(
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra("openCall", true),
            noAnimation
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
