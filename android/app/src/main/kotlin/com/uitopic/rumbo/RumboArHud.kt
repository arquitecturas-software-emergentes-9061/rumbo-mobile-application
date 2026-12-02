package com.uitopic.rumbo

import android.app.Activity
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.text.TextUtils
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView

/** Android controls layered over Unity's full-screen camera surface. */
internal class RumboArHud(
    private val activity: Activity,
    destination: String,
    showMap: () -> Unit,
    endRoute: () -> Unit,
    recalibrate: () -> Unit,
    alignHeading: () -> Unit,
    confirmDoorArrival: () -> Unit,
) {
    private val blue = Color.rgb(22, 62, 216)
    private val ink = Color.rgb(18, 30, 50)
    private val root = FrameLayout(activity)
    private val status = label("Preparando la cámara…", 20, ink, true)
    private val direction = label("↑", 30, Color.WHITE, true).apply {
        gravity = Gravity.CENTER
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
    }
    private val directionBox = FrameLayout(activity).apply {
        background = GradientDrawable().apply {
            setColor(blue)
            cornerRadius = dp(12).toFloat()
        }
        addView(direction, FrameLayout.LayoutParams(-1, -1))
        visibility = View.GONE
    }
    private val progressLabel = label("0 % completado", 12, blue, true)
    private val progress = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal)
    private var calibrated = false
    private var worldGuideInView = false
    private var hasDirection = false
    private val arrivalButton = button("Estoy en la puerta", Color.WHITE, blue, confirmDoorArrival).apply {
        visibility = View.GONE
    }
    private val alignmentButton = button("Alinear guía", ink, 0xFFE9EEFB.toInt()) {
        if (calibrated) recalibrate() else alignHeading()
    }.apply { isEnabled = false }
    private val back = if (android.os.Build.VERSION.SDK_INT >= 33) android.window.OnBackInvokedCallback {
        showMap()
    } else null

    init {
        val top = panel(0xEF19253A.toInt())
        top.addView(label("Rumbo", 13, 0xFFE0E8FF.toInt(), true))
        top.addView(label(destination, 19, Color.WHITE, true).apply {
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
        })
        root.addView(top, anchored(Gravity.TOP))

        val bottom = panel(0xFFF6F8FF.toInt())
        bottom.addView(LinearLayout(activity).apply {
            gravity = Gravity.CENTER_VERTICAL
            addView(directionBox, LinearLayout.LayoutParams(dp(46), dp(46)).apply {
                marginEnd = dp(12)
            })
            addView(status, LinearLayout.LayoutParams(0, -2, 1f))
        })
        progressLabel.gravity = Gravity.END
        bottom.addView(progressLabel, LinearLayout.LayoutParams(-1, -2).apply {
            topMargin = dp(8)
        })
        progress.max = 100
        progress.progressTintList = ColorStateList.valueOf(blue)
        progress.contentDescription = "Progreso del recorrido"
        bottom.addView(progress, LinearLayout.LayoutParams(-1, dp(15)))
        bottom.addView(arrivalButton, LinearLayout.LayoutParams(-1, -2))
        val actions = LinearLayout(activity)
        actions.addView(button("Ver en 2D", blue, 0xFFDFE7FF.toInt(), showMap), actionLayout())
        actions.addView(alignmentButton, actionLayout())
        actions.addView(button("Finalizar", 0xFF9B242B.toInt(), 0xFFFCE3E4.toInt(), endRoute), actionLayout())
        bottom.addView(actions)
        root.addView(bottom, anchored(Gravity.BOTTOM))
        root.setOnApplyWindowInsetsListener { _, insets ->
            @Suppress("DEPRECATION")
            root.setPadding(insets.systemWindowInsetLeft, insets.systemWindowInsetTop,
                insets.systemWindowInsetRight, insets.systemWindowInsetBottom)
            insets
        }
        activity.addContentView(root, ViewGroup.LayoutParams(-1, -1))
        if (android.os.Build.VERSION.SDK_INT >= 33 && back != null) {
            activity.onBackInvokedDispatcher.registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_OVERLAY, back)
        }
        root.requestApplyInsets()
    }

    fun update(message: String, percent: Int) {
        if (message.isNotBlank()) status.text = message
        val completed = percent.coerceIn(0, 100)
        progress.progress = completed
        progressLabel.text = "$completed % completado"
    }

    fun onArState(state: String, reason: String) {
        when (state) {
            "guidance" -> {
                val fields = reason.split(';')
                val angle = fields.firstOrNull { it.startsWith("angle=") }
                    ?.substringAfter('=')?.toIntOrNull()
                // Older Unity exports still rely on this native fallback.
                hasDirection = "guideOwner=unity" !in fields && angle != null && angle in -180..180
                if (hasDirection && angle != null) direction.rotation = angle.toFloat()
            }
            "guide_in_view" -> worldGuideInView = reason.substringAfterLast(';') == "in_view"
            "door_confirmation_ready" -> {
                arrivalButton.visibility = View.VISIBLE
                arrivalButton.isEnabled = true
            }
            "normal" -> arrivalButton.isEnabled = true
            "lost", "limited", "arrived" -> {
                hasDirection = false
                arrivalButton.isEnabled = false
            }
            "navigation_guide" -> if (reason.substringAfterLast(';') in
                setOf("tracking_unreliable", "location_unknown", "calibration_required", "arrived")) {
                hasDirection = false
            }
            "heading_alignment_ready" -> {
                calibrated = false
                alignmentButton.text = "Alinear guía"
                alignmentButton.isEnabled = true
            }
            "calibration_accepted" -> {
                calibrated = true
                alignmentButton.text = "Recalibrar"
                alignmentButton.isEnabled = true
            }
            "calibration_required", "heading_alignment_unavailable" -> {
                hasDirection = false
                worldGuideInView = false
                arrivalButton.visibility = View.GONE
                calibrated = false
                alignmentButton.text = "Alinear guía"
                alignmentButton.isEnabled = false
            }
        }
        directionBox.visibility = if (hasDirection && !worldGuideInView) View.VISIBLE else View.GONE
    }

    fun remove() {
        if (android.os.Build.VERSION.SDK_INT >= 33 && back != null) {
            activity.onBackInvokedDispatcher.unregisterOnBackInvokedCallback(back)
        }
        (root.parent as? ViewGroup)?.removeView(root)
    }

    private fun dp(value: Int) = (value * activity.resources.displayMetrics.density + .5f).toInt()
    private fun anchored(gravity: Int) = FrameLayout.LayoutParams(-1, -2, gravity).apply {
        setMargins(dp(12), dp(12), dp(12), dp(12))
    }

    private fun panel(color: Int) = LinearLayout(activity).apply {
        orientation = LinearLayout.VERTICAL
        setPadding(dp(14), dp(12), dp(14), dp(12))
        background = GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(16).toFloat()
        }
    }

    private fun label(value: String, size: Int, color: Int, bold: Boolean) = TextView(activity).apply {
        text = value
        textSize = size.toFloat()
        setTextColor(color)
        if (bold) setTypeface(typeface, Typeface.BOLD)
    }

    private fun actionLayout() = LinearLayout.LayoutParams(0, -2, 1f).apply {
        setMargins(dp(3), dp(6), dp(3), 0)
    }

    private fun button(title: String, foreground: Int, fill: Int, action: () -> Unit) = Button(activity).apply {
        text = title
        isAllCaps = false
        setTextColor(foreground)
        backgroundTintList = ColorStateList.valueOf(fill)
        setPadding(dp(2), 0, dp(2), 0)
        minHeight = dp(48)
        setOnClickListener { action() }
    }
}
