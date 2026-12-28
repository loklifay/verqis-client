package io.verqis.client

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.util.TypedValue
import android.view.GestureDetector
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.SeekBar
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.core.content.ContextCompat
import androidx.lifecycle.lifecycleScope
import io.verqis.client.service.TunnelStateFile
import io.verqis.client.util.Log
import java.text.NumberFormat
import kotlin.math.abs
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private const val TAG = "WidgetConfigure"

/** The cells of a common launcher grid in dp, which the preview is drawn at. */
private const val CELL_WIDTH_DP = 86
private const val CELL_HEIGHT_DP = 98
private const val CELL_GAP_DP = 12

/** The arrows and the margins around the preview. */
private const val PREVIEW_INSET_DP = 136

/**
 * The launcher opens it from Android 12 as often as asked, earlier once at placement. One widget's face for
 * each size and its own background: the wallpaper behind, the widget on it in its real size, as it will stand.
 */
class WidgetConfigureActivity : ComponentActivity() {

    private var widgetId = AppWidgetManager.INVALID_APPWIDGET_ID

    /** Null until the stored one is read, as an edit of any other would be written over it. */
    private var setup: WidgetSetup? = null
    private var shown = WidgetSize.ONE_BY_ONE
    private var placed: WidgetSize? = null
    private var paint: WidgetPaint? = null

    private lateinit var sizes: LinearLayout
    private lateinit var preview: FrameLayout
    private lateinit var faceName: TextView
    private lateinit var dots: LinearLayout
    private lateinit var transparency: SeekBar
    private lateinit var transparencyValue: TextView
    private lateinit var taps: LinearLayout

    override fun attachBaseContext(newBase: Context) {
        super.attachBaseContext(newBase.localized())
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        widgetId = intent.getIntExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, AppWidgetManager.INVALID_APPWIDGET_ID)
        // A placement dismissed here still keeps its widget: the screen is optional.
        setResult(RESULT_OK, Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId))
        setContentView(R.layout.widget_configure)
        sizes = findViewById(R.id.configureSizes)
        preview = findViewById(R.id.configurePreview)
        faceName = findViewById(R.id.configureFaceName)
        dots = findViewById(R.id.configureDots)
        transparency = findViewById(R.id.configureTransparency)
        transparencyValue = findViewById(R.id.configureTransparencyValue)
        taps = findViewById(R.id.configureTap)
        findViewById<View>(R.id.configurePrevious).setOnClickListener { page(-1) }
        findViewById<View>(R.id.configureNext).setOnClickListener { page(1) }
        findViewById<View>(R.id.configureDone).setOnClickListener { finish() }
        listenToSwipes(findViewById(R.id.configureSwipe))
        transparency.max = WIDGET_TRANSPARENCY_MAX / WIDGET_TRANSPARENCY_STEP
        transparency.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
            override fun onProgressChanged(bar: SeekBar, progress: Int, fromUser: Boolean) {
                if (!fromUser) return
                fade(progress * WIDGET_TRANSPARENCY_STEP)
            }

            override fun onStartTrackingTouch(bar: SeekBar) = Unit

            override fun onStopTrackingTouch(bar: SeekBar) = Unit
        })

        val manager = AppWidgetManager.getInstance(this)
        lifecycleScope.launch {
            val look = WidgetLookStore.get()
            val read = withContext(Dispatchers.IO) { widgetPaint(TunnelStateFile.read()) }
            setup = look.setupOf(widgetId)
            placed = manager?.let { placedSize(it) }
            shown = placed ?: WidgetSize.ONE_BY_ONE
            paint = read
            bind()
            // A launcher that opens this screen at placement leaves the first paint to it.
            applicationContext.refreshConnectionWidget(widgetId)
        }
    }

    private fun placedSize(manager: AppWidgetManager): WidgetSize? = try {
        manager.getAppWidgetOptions(widgetId)
            ?.let { widgetSizeOf(it.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH), it.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT)) }
            ?.takeIf { manager.getAppWidgetInfo(widgetId) != null }
    } catch (e: Exception) {
        Log.w(TAG, "Failed to ask for the widget size: ${e.javaClass.simpleName}")
        null
    }

    private fun listenToSwipes(surface: View) {
        val detector = GestureDetector(this, object : GestureDetector.SimpleOnGestureListener() {
            override fun onDown(e: MotionEvent): Boolean = true

            override fun onFling(e1: MotionEvent?, e2: MotionEvent, velocityX: Float, velocityY: Float): Boolean {
                if (abs(velocityX) < abs(velocityY)) return false
                // A swipe to the left brings the next look in from the right.
                page(if (velocityX < 0) 1 else -1)
                return true
            }
        })
        surface.setOnTouchListener { view, event ->
            if (event.action == MotionEvent.ACTION_UP) view.performClick()
            detector.onTouchEvent(event)
        }
    }

    private fun page(step: Int) {
        val faces = WidgetFaceKind.of(shown)
        change { it.with(faces[(faces.indexOf(it.face(shown)) + step).mod(faces.size)]) }
    }

    private fun change(edit: (WidgetSetup) -> WidgetSetup) {
        edited(edit) ?: return
        bind()
    }

    private fun edited(edit: (WidgetSetup) -> WidgetSetup): WidgetSetup? {
        val next = edit(setup ?: return null)
        setup = next
        WidgetLookStore.offerSetup(widgetId, next)
        return next
    }

    /** On the preview as it stands: a slider moves faster than the faces are built. */
    private fun fade(percent: Int) {
        val next = edited { it.copy(transparency = percent) } ?: return
        next.face(shown).faded.forEach { preview.findViewById<ImageView>(it)?.imageAlpha = widgetBackgroundAlpha(percent) }
        bindTransparency(percent)
    }

    private fun bindTransparency(percent: Int) {
        // The application language, which the process default may not be.
        transparencyValue.text = NumberFormat.getPercentInstance(resources.configuration.locales[0]).format(percent / 100.0)
    }

    private fun bind() {
        val paint = paint ?: return
        val setup = setup ?: return
        bindSizes()
        val face = setup.face(shown)
        preview.removeAllViews()
        val (width, height) = previewSize(shown)
        try {
            preview.addView(faceViews(face, paint, setup).apply(this, preview), FrameLayout.LayoutParams(width, height))
        } catch (e: RuntimeException) {
            Log.e(TAG, "The preview could not be drawn: ${e.javaClass.simpleName}")
        }
        faceName.text = getString(face.title)
        bindDots(face)
        transparency.progress = setup.transparency / WIDGET_TRANSPARENCY_STEP
        bindTransparency(setup.transparency)
        bindTaps(setup.tap)
    }

    private fun bindTaps(current: WidgetTap) {
        taps.removeAllViews()
        WidgetTap.entries.forEach { tap ->
            val choice = tab(getString(tap.title), tap == current).apply {
                setOnClickListener { change { it.copy(tap = tap) } }
            }
            taps.addView(choice, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        }
    }

    private fun bindSizes() {
        sizes.removeAllViews()
        WidgetSize.entries.forEach { size ->
            val tab = tab(size.label, size == shown).apply {
                if (size == placed) {
                    setCompoundDrawablesRelativeWithIntrinsicBounds(0, 0, R.drawable.configure_here, 0)
                    compoundDrawablePadding = dp(4)
                }
                setOnClickListener {
                    shown = size
                    bind()
                }
            }
            sizes.addView(tab, LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.MATCH_PARENT, 1f))
        }
    }

    private fun tab(label: String, on: Boolean): TextView = TextView(this).apply {
        text = label
        gravity = Gravity.CENTER
        setTextSize(TypedValue.COMPLEX_UNIT_SP, 12.5f)
        setTextColor(if (on) ContextCompat.getColor(context, R.color.widgetTextPrimary) else WHITE)
        if (on) setBackgroundResource(R.drawable.configure_tab_on)
        isSelected = on
    }

    private fun bindDots(face: WidgetFaceKind) {
        dots.removeAllViews()
        WidgetFaceKind.of(shown).forEach { each ->
            val dot = ImageView(this).apply {
                setImageResource(if (each == face) R.drawable.configure_dot_on else R.drawable.configure_dot)
            }
            dots.addView(dot, LinearLayout.LayoutParams(LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT).apply {
                marginStart = dp(3)
                marginEnd = dp(3)
            })
        }
    }

    /** The size the widget takes on a common grid, narrowed where the screen with the arrows has less. */
    private fun previewSize(size: WidgetSize): Pair<Int, Int> {
        val width = dp(size.columns * CELL_WIDTH_DP - CELL_GAP_DP)
        val room = resources.displayMetrics.widthPixels - dp(PREVIEW_INSET_DP)
        return minOf(width, room) to dp(size.rows * CELL_HEIGHT_DP - CELL_GAP_DP)
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private companion object {
        const val WHITE = 0xFFFFFFFF.toInt()
    }
}

internal val WidgetTap.title: Int
    get() = when (this) {
        WidgetTap.TOGGLE -> R.string.widgetTapToggle
        WidgetTap.OPEN_APP -> R.string.widgetTapApp
        WidgetTap.OPEN_SERVERS -> R.string.widgetTapServers
    }

internal val WidgetFaceKind.title: Int
    get() = when (this) {
        WidgetFaceKind.RING -> R.string.widgetFaceRing
        WidgetFaceKind.MARK -> R.string.widgetFaceMark
        WidgetFaceKind.LINE -> R.string.widgetFaceLine
        WidgetFaceKind.MARK_AND_WORD -> R.string.widgetFaceMarkAndWord
        WidgetFaceKind.TWO_ZONES -> R.string.widgetFaceTwoZones
        WidgetFaceKind.STRIP -> R.string.widgetFaceStrip
        WidgetFaceKind.SEARCH -> R.string.widgetFaceSearch
        WidgetFaceKind.BARE -> R.string.widgetFaceBare
        WidgetFaceKind.BIG_BUTTON -> R.string.widgetFaceBigButton
        WidgetFaceKind.SERVER_CARD -> R.string.widgetFaceServerCard
        WidgetFaceKind.SCENE -> R.string.widgetFaceScene
        WidgetFaceKind.WORD -> R.string.widgetFaceWord
        WidgetFaceKind.MINI_APP -> R.string.widgetFaceMiniApp
        WidgetFaceKind.GLASS -> R.string.widgetFaceGlass
    }
