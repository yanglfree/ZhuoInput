package com.youdroid.inputmethod.zhuo.ime

import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.GridLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView

/**
 * Custom Sogou-style bottom-right diagonal-split `全部 / 单字` toggle button for the expanded
 * candidate panel.
 */
private class DiagonalFilterButton(context: Context) : View(context) {
    var singleCharOnly: Boolean = false
        set(value) {
            if (field != value) {
                field = value
                invalidate()
            }
        }
    var filterEnabled: Boolean = true
        set(value) {
            if (field != value) {
                field = value
                isEnabled = value
                invalidate()
            }
        }
    var primaryColor: Int = Color.parseColor("#141820")
    var secondaryColor: Int = Color.parseColor("#6B7280")
    var accentColor: Int = Color.parseColor("#2563EB")
    var dividerColor: Int = Color.parseColor("#CBD5E1")

    private val slashPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeWidth = 2f
        style = Paint.Style.STROKE
    }
    private val textPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        textAlign = Paint.Align.LEFT
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        val w = width.toFloat()
        val h = height.toFloat()
        if (w <= 0f || h <= 0f) return
        val alphaScale = if (filterEnabled) 255 else 115

        // Diagonal slash across center
        slashPaint.color = dividerColor
        slashPaint.alpha = alphaScale
        val cx = w * 0.5f
        val cy = h * 0.5f
        val dx = w * 0.12f
        val dy = h * 0.16f
        canvas.drawLine(cx - dx, cy + dy, cx + dx, cy - dy, slashPaint)

        // Top-left "全部"
        textPaint.textAlign = Paint.Align.LEFT
        textPaint.textSize = sp(if (singleCharOnly) 11f else 14f)
        textPaint.isFakeBoldText = !singleCharOnly
        textPaint.color = if (singleCharOnly) secondaryColor else primaryColor
        textPaint.alpha = alphaScale
        canvas.drawText("全部", dp(7).toFloat(), h * 0.36f, textPaint)

        // Bottom-right "单字"
        textPaint.textAlign = Paint.Align.RIGHT
        textPaint.textSize = sp(if (singleCharOnly) 14f else 11f)
        textPaint.isFakeBoldText = singleCharOnly
        textPaint.color = if (singleCharOnly) accentColor else secondaryColor
        textPaint.alpha = alphaScale
        canvas.drawText("单字", w - dp(7).toFloat(), h * 0.80f, textPaint)
    }

    private fun dp(value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        resources.displayMetrics
    ).toInt()

    private fun sp(value: Float): Float = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_SP,
        value,
        resources.displayMetrics
    )
}

/** Lightweight native Android soft keyboard view for [ZhuoInputMethodService]. */
class ZhuoKeyboardView(context: Context) : LinearLayout(context) {
    var onCharacterTap: ((String) -> Unit)? = null
    var onMobileKeyTap: ((Int) -> Unit)? = null
    var onSelectCandidateInPage: ((Int) -> Unit)? = null
    var onSelectCandidateGlobal: ((Int) -> Unit)? = null
    var onSuppressCandidateGlobal: ((Int) -> Unit)? = null
    var onPeekCandidates: (() -> List<AndroidCandidateItem>)? = null
    var onToggleMode: (() -> Unit)? = null
    var onToggleCharset: (() -> Unit)? = null
    var onToggleLayout: ((String) -> Unit)? = null
    var onFilterT9Syllable: ((String) -> Unit)? = null
    var onDirectCommit: ((String) -> Unit)? = null
    var onVoiceStart: (() -> Unit)? = null
    var onVoiceStop: (() -> Unit)? = null
    var onHideRequested: (() -> Unit)? = null
    var onHandwritingStrokes: ((List<List<HandwritingCanvasView.PointF2>>) -> Unit)? = null
    var onHandwritingCommitAt: ((Int) -> Unit)? = null
    var onHandwritingReset: (() -> Unit)? = null

    private enum class OverlayMode {
        NONE,
        SYMBOLS,
        EXPANDED,
        QUICK_MENU,
        LAYOUT_PICKER,
        EMOJI,
        VOICE
    }

    private var layoutMode = "qwerty" // "qwerty" | "t9" | "handwriting"
    private var overlayMode = OverlayMode.NONE
    private var isShifted = false
    private var isChineseMode = true
    private var isTraditional = false
    private var isComposing = false
    private var hasHandwritingCandidates = false
    private var hasAssociativeCandidates = false
    private var hasFadedPendingCommit = false
    private var expandedSingleCharOnly = false
    private var lastT9Syllables: List<String> = emptyList()
    private var lastActiveT9Syllable: String? = null
    private var hwAutoCommitMs = 950L
    private var hwStrokeWidthDp = 5f
    private var hwInkColorName = "theme"
    private var hwClearButton: Button? = null
    private var hwConfirmButton: Button? = null
    private var qwertyLangButton: Button? = null
    private var t9LangButton: Button? = null
    private var voiceStatusText: TextView? = null
    private var voiceActionButton: Button? = null
    private var isVoiceListening = false

    private val hwFadeRunnable = Runnable {
        if (hwCanvas.hasVisibleStrokes()) {
            hasFadedPendingCommit = hasHandwritingCandidates
            hwCanvas.clearStrokes()
            syncHandwritingButtons()
        }
    }

    private var bgColor = Color.parseColor("#D6DAE2")
    private var barBgColor = Color.parseColor("#ECEFF4")
    private var keyBgColor = Color.WHITE
    private var actionKeyBgColor = Color.parseColor("#BDC4D0")
    private var accentColor = Color.parseColor("#2563EB")
    private var textPrimary = Color.parseColor("#141820")
    private var textSecondary = Color.parseColor("#6B7280")
    private var dividerColor = Color.parseColor("#CBD5E1")

    private val preeditLabel = TextView(context)
    private val headerBarContainer = FrameLayout(context)
    private val idleToolbarRow = LinearLayout(context)
    private val candidateBarScroll = HorizontalScrollView(context)
    private val candidateStrip = LinearLayout(context)
    private val deckContainer = FrameLayout(context)
    private val qwertyView: LinearLayout
    private val t9View: LinearLayout
    private val handwritingView: LinearLayout
    private val hwCanvas = HandwritingCanvasView(context)
    private val t9SyllableColumn = LinearLayout(context)
    private val symbolsView: LinearLayout
    private val quickMenuView: LinearLayout
    private val layoutPickerView: LinearLayout
    private val emojiView: LinearLayout
    private val voiceView: LinearLayout
    private val expandedRootView: LinearLayout
    private val expandedRailScroll = ScrollView(context)
    private val expandedT9SyllableColumn = LinearLayout(context)
    private val expandedGrid = GridLayout(context)
    private val expandedScroll = ScrollView(context)
    private val expandedFilterButton = DiagonalFilterButton(context)
    private val letterButtons = mutableListOf<Button>()

    private val commonEmojis = listOf(
        "😂", "🤣", "😊", "😍", "😘", "😭", "😅",
        "🙏", "👍", "👌", "👏", "❤️", "🔥", "🎉",
        "🤔", "😎", "🥳", "😴", "🥺", "😤", "🤝",
        "😀", "😉", "😇", "🥰", "😋", "😜", "🤗"
    )

    init {
        orientation = VERTICAL
        setPadding(dp(4), dp(4), dp(4), dp(6))
        setBackgroundColor(bgColor)

        preeditLabel.apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            setTextColor(textPrimary)
            setPadding(dp(10), dp(3), dp(10), dp(3))
            visibility = View.GONE
        }
        addView(preeditLabel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        idleToolbarRow.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(barBgColor)
            setPadding(dp(8), dp(4), dp(8), dp(4))
        }
        candidateBarScroll.apply {
            isHorizontalScrollBarEnabled = false
            setBackgroundColor(barBgColor)
            visibility = View.GONE
        }
        candidateStrip.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(6), dp(4), dp(6), dp(4))
        }
        candidateBarScroll.addView(candidateStrip)
        headerBarContainer.addView(idleToolbarRow, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        headerBarContainer.addView(candidateBarScroll, FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        addView(headerBarContainer, LayoutParams(LayoutParams.MATCH_PARENT, dp(46)))

        qwertyView = buildQwertyDeck()
        t9View = buildT9Deck()
        handwritingView = buildHandwritingDeck()
        symbolsView = buildSymbolsDeck()
        quickMenuView = buildQuickMenuDeck()
        layoutPickerView = buildLayoutPickerDeck()
        emojiView = buildEmojiDeck()
        voiceView = buildVoiceDeck()
        expandedRootView = buildExpandedDeck()

        deckContainer.addView(qwertyView)
        deckContainer.addView(t9View)
        deckContainer.addView(handwritingView)
        deckContainer.addView(symbolsView)
        deckContainer.addView(quickMenuView)
        deckContainer.addView(layoutPickerView)
        deckContainer.addView(emojiView)
        deckContainer.addView(voiceView)
        deckContainer.addView(expandedRootView)
        addView(deckContainer, LayoutParams(LayoutParams.MATCH_PARENT, dp(216)))

        renderToolbar()
        syncDeckVisibility()
    }

    fun applyThemePreset(preset: String) {
        when (preset) {
            "ink_dark" -> {
                bgColor = Color.parseColor("#0F1115")
                barBgColor = Color.parseColor("#171A21")
                keyBgColor = Color.parseColor("#252932")
                actionKeyBgColor = Color.parseColor("#1D2028")
                accentColor = Color.parseColor("#38BDF8")
                textPrimary = Color.parseColor("#F8FAFC")
                textSecondary = Color.parseColor("#94A3B8")
                dividerColor = Color.parseColor("#334155")
            }
            "sogou_blue" -> {
                bgColor = Color.parseColor("#E7EFFA")
                barBgColor = Color.parseColor("#F5F9FF")
                keyBgColor = Color.WHITE
                actionKeyBgColor = Color.parseColor("#CEDCF0")
                accentColor = Color.parseColor("#0A6CFF")
                textPrimary = Color.parseColor("#0F213A")
                textSecondary = Color.parseColor("#64748B")
                dividerColor = Color.parseColor("#CBD5E1")
            }
            "warm_paper" -> {
                bgColor = Color.parseColor("#EBE4D8")
                barBgColor = Color.parseColor("#F7F2E8")
                keyBgColor = Color.parseColor("#FFFCF5")
                actionKeyBgColor = Color.parseColor("#D8CEBC")
                accentColor = Color.parseColor("#B45309")
                textPrimary = Color.parseColor("#2C2217")
                textSecondary = Color.parseColor("#78716C")
                dividerColor = Color.parseColor("#D6CFC2")
            }
            else -> {
                bgColor = Color.parseColor("#D6DAE2")
                barBgColor = Color.parseColor("#ECEFF4")
                keyBgColor = Color.WHITE
                actionKeyBgColor = Color.parseColor("#BDC4D0")
                accentColor = Color.parseColor("#2563EB")
                textPrimary = Color.parseColor("#141820")
                textSecondary = Color.parseColor("#6B7280")
                dividerColor = Color.parseColor("#CBD5E1")
            }
        }
        setBackgroundColor(bgColor)
        idleToolbarRow.setBackgroundColor(barBgColor)
        candidateBarScroll.setBackgroundColor(barBgColor)
        preeditLabel.setTextColor(textPrimary)
        expandedFilterButton.primaryColor = textPrimary
        expandedFilterButton.secondaryColor = textSecondary
        expandedFilterButton.accentColor = accentColor
        expandedFilterButton.dividerColor = dividerColor
        expandedFilterButton.invalidate()
        applyHandwritingCanvasStyle()
        renderToolbar()
    }

    fun applyHandwritingConfig(strokeWidthDp: Float, autoCommitMs: Long, inkColorName: String) {
        hwStrokeWidthDp = strokeWidthDp.coerceIn(3f, 9f)
        hwAutoCommitMs = autoCommitMs.coerceIn(0L, 2000L)
        hwInkColorName = inkColorName
        applyHandwritingCanvasStyle()
    }

    fun updateVoiceState(listening: Boolean, statusMessage: String) {
        isVoiceListening = listening
        voiceStatusText?.text = statusMessage
        voiceActionButton?.text = if (listening) "停止语音" else "开始语音输入"
        voiceActionButton?.background = roundedBg(if (listening) Color.parseColor("#DC2626") else accentColor, 18)
    }

    private fun applyHandwritingCanvasStyle() {
        val ink = when (hwInkColorName) {
            "ink" -> if (Color.luminance(bgColor) < 0.4f) Color.WHITE else Color.parseColor("#111827")
            "blue" -> accentColor
            "crimson" -> Color.parseColor("#DC2626")
            else -> textPrimary
        }
        hwCanvas.background = roundedBg(keyBgColor, 10)
        hwCanvas.applyStyle(ink, hwStrokeWidthDp, textPrimary)
    }

    fun setLayoutMode(mode: String) {
        layoutMode = mode
        if (overlayMode == OverlayMode.VOICE) {
            onVoiceStop?.invoke()
        }
        overlayMode = OverlayMode.NONE
        expandedSingleCharOnly = false
        removeCallbacks(hwFadeRunnable)
        hwCanvas.clearStrokes()
        hasHandwritingCandidates = false
        hasAssociativeCandidates = false
        hasFadedPendingCommit = false
        syncHandwritingButtons()
        renderToolbar()
        syncDeckVisibility()
    }

    fun setHandwritingModelReady(ready: Boolean) {
        hwCanvas.placeholderText = if (ready) "手写区 · 支持连笔/叠写" else "未加载手写字库"
    }

    fun clearCandidates() {
        preeditLabel.visibility = View.GONE
        isComposing = false
        if (overlayMode == OverlayMode.EXPANDED) {
            overlayMode = OverlayMode.NONE
        }
        expandedSingleCharOnly = false
        hasHandwritingCandidates = false
        hasAssociativeCandidates = false
        hasFadedPendingCommit = false
        removeCallbacks(hwFadeRunnable)
        hwCanvas.clearStrokes()
        syncHandwritingButtons()
        renderToolbar()
        syncDeckVisibility()
    }

    fun updateOutcome(
        outcome: AndroidKeyOutcome,
        t9Syllables: List<String>,
        activeT9Syllable: String?,
        handwritingMode: Boolean = false,
        associativeMode: Boolean = false
    ) {
        isChineseMode = outcome.isChineseMode
        isTraditional = outcome.isTraditional
        isComposing = outcome.preeditText.isNotEmpty()
        hasHandwritingCandidates = handwritingMode && outcome.candidates.isNotEmpty()
        hasAssociativeCandidates = associativeMode && outcome.candidates.isNotEmpty()
        lastT9Syllables = t9Syllables
        lastActiveT9Syllable = activeT9Syllable
        syncLangButtons()

        if (isComposing) {
            preeditLabel.text = outcome.preeditText
            preeditLabel.visibility = View.VISIBLE
            renderCandidates(outcome)
        } else if (outcome.candidates.isNotEmpty()) {
            preeditLabel.visibility = View.GONE
            renderCandidates(outcome)
        } else {
            preeditLabel.visibility = View.GONE
            if (overlayMode == OverlayMode.EXPANDED) {
                overlayMode = OverlayMode.NONE
            }
            renderToolbar()
        }
        renderT9Syllables(t9Syllables, activeT9Syllable)
        if (overlayMode == OverlayMode.EXPANDED) {
            renderExpandedGrid()
        }
        syncHandwritingButtons()
        syncDeckVisibility()
    }

    private fun setOverlay(next: OverlayMode) {
        if (overlayMode == OverlayMode.VOICE && next != OverlayMode.VOICE) {
            onVoiceStop?.invoke()
        }
        overlayMode = next
        if (next == OverlayMode.EXPANDED) {
            expandedSingleCharOnly = false
            renderExpandedGrid()
        }
        syncDeckVisibility()
        if (!isComposing && !hasHandwritingCandidates && !hasAssociativeCandidates) {
            renderToolbar()
        }
    }

    private fun syncDeckVisibility() {
        val isExpanded = overlayMode == OverlayMode.EXPANDED
        headerBarContainer.visibility = if (isExpanded) View.GONE else View.VISIBLE
        val deckHeightDp = if (isExpanded) 256 else 216
        val lp = deckContainer.layoutParams
        if (lp != null && lp.height != dp(deckHeightDp)) {
            lp.height = dp(deckHeightDp)
            deckContainer.layoutParams = lp
        }

        qwertyView.visibility = if (overlayMode == OverlayMode.NONE && layoutMode == "qwerty") View.VISIBLE else View.GONE
        t9View.visibility = if (overlayMode == OverlayMode.NONE && layoutMode == "t9") View.VISIBLE else View.GONE
        handwritingView.visibility = if (overlayMode == OverlayMode.NONE && layoutMode == "handwriting") View.VISIBLE else View.GONE
        symbolsView.visibility = if (overlayMode == OverlayMode.SYMBOLS) View.VISIBLE else View.GONE
        quickMenuView.visibility = if (overlayMode == OverlayMode.QUICK_MENU) View.VISIBLE else View.GONE
        layoutPickerView.visibility = if (overlayMode == OverlayMode.LAYOUT_PICKER) View.VISIBLE else View.GONE
        emojiView.visibility = if (overlayMode == OverlayMode.EMOJI) View.VISIBLE else View.GONE
        voiceView.visibility = if (overlayMode == OverlayMode.VOICE) View.VISIBLE else View.GONE
        expandedRootView.visibility = if (isExpanded) View.VISIBLE else View.GONE
    }

    private fun syncLangButtons() {
        val label = if (isChineseMode) "中/英" else "英/中"
        qwertyLangButton?.text = label
        t9LangButton?.text = label
    }

    /** 6 evenly-spaced circular icon buttons matching Sogou idle toolbar. */
    private fun renderToolbar() {
        idleToolbarRow.visibility = View.VISIBLE
        candidateBarScroll.visibility = View.GONE
        idleToolbarRow.removeAllViews()

        val items = listOf(
            Triple("卓", overlayMode == OverlayMode.QUICK_MENU) {
                setOverlay(if (overlayMode == OverlayMode.QUICK_MENU) OverlayMode.NONE else OverlayMode.QUICK_MENU)
            },
            Triple("☺", overlayMode == OverlayMode.EMOJI) {
                setOverlay(if (overlayMode == OverlayMode.EMOJI) OverlayMode.NONE else OverlayMode.EMOJI)
            },
            Triple("⌨", overlayMode == OverlayMode.LAYOUT_PICKER) {
                setOverlay(if (overlayMode == OverlayMode.LAYOUT_PICKER) OverlayMode.NONE else OverlayMode.LAYOUT_PICKER)
            },
            Triple("🎤", overlayMode == OverlayMode.VOICE) {
                setOverlay(if (overlayMode == OverlayMode.VOICE) OverlayMode.NONE else OverlayMode.VOICE)
            },
            Triple(if (isTraditional) "繁" else "简", isTraditional) {
                onToggleCharset?.invoke()
            },
            Triple("⌄", false) {
                onHideRequested?.invoke()
            }
        )

        for ((label, active, action) in items) {
            val slot = FrameLayout(context)
            val btn = Button(context).apply {
                text = label
                isAllCaps = false
                setTextSize(TypedValue.COMPLEX_UNIT_SP, if (label == "卓") 15f else 14f)
                setTextColor(if (active) accentColor else textPrimary)
                background = GradientDrawable().apply {
                    shape = GradientDrawable.OVAL
                    setColor(keyBgColor)
                }
                setPadding(0, 0, 0, 0)
                setOnClickListener { action() }
            }
            val size = dp(36)
            slot.addView(btn, FrameLayout.LayoutParams(size, size, Gravity.CENTER))
            idleToolbarRow.addView(slot, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))
        }
    }

    private fun renderCandidates(outcome: AndroidKeyOutcome) {
        idleToolbarRow.visibility = View.GONE
        candidateBarScroll.visibility = View.VISIBLE
        candidateStrip.removeAllViews()
        outcome.candidates.forEachIndexed { idx, item ->
            val display = if (item.comment.isNotEmpty()) "${item.text} ${item.comment}" else item.text
            val btn = Button(context).apply {
                text = display
                isAllCaps = false
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
                val highlighted = idx == outcome.highlightedIndex
                setTextColor(if (highlighted) accentColor else textPrimary)
                background = roundedBg(if (highlighted) keyBgColor else Color.TRANSPARENT, 6)
                setPadding(dp(10), dp(2), dp(10), dp(2))
                setOnClickListener {
                    if (hasHandwritingCandidates || hasAssociativeCandidates) {
                        removeCallbacks(hwFadeRunnable)
                        hwCanvas.clearStrokes()
                        hasFadedPendingCommit = false
                        onHandwritingCommitAt?.invoke(idx)
                    } else {
                        onSelectCandidateInPage?.invoke(idx)
                    }
                }
            }
            candidateStrip.addView(btn, MarginLayoutParams(LayoutParams.WRAP_CONTENT, dp(36)).apply {
                rightMargin = dp(4)
            })
        }
        val expandBtn = Button(context).apply {
            text = "⌄"
            isAllCaps = false
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 18f)
            setTextColor(textSecondary)
            background = roundedBg(Color.TRANSPARENT, 6)
            setPadding(dp(10), 0, dp(10), 0)
            setOnClickListener { setOverlay(OverlayMode.EXPANDED) }
        }
        candidateStrip.addView(expandBtn, MarginLayoutParams(dp(40), dp(36)))
    }

    /** Sogou-style 3-column expanded candidate panel. */
    private fun buildExpandedDeck(): LinearLayout {
        val root = LinearLayout(context).apply {
            orientation = HORIZONTAL
            setBackgroundColor(barBgColor)
        }

        expandedT9SyllableColumn.orientation = VERTICAL
        expandedRailScroll.apply {
            setBackgroundColor(barBgColor)
            addView(expandedT9SyllableColumn)
        }
        root.addView(expandedRailScroll, LayoutParams(dp(56), LayoutParams.MATCH_PARENT))

        expandedGrid.columnCount = 4
        expandedScroll.apply {
            setBackgroundColor(keyBgColor)
            addView(expandedGrid)
        }
        root.addView(expandedScroll, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

        val rightCol = LinearLayout(context).apply {
            orientation = VERTICAL
            setBackgroundColor(actionKeyBgColor)
        }
        rightCol.addView(makeExpandedRightAction("返回") {
            setOverlay(OverlayMode.NONE)
        }, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        rightCol.addView(makeExpandedRightAction("⌫") {
            if (hasHandwritingCandidates || hasAssociativeCandidates) {
                hwCanvas.undoLastStroke()
                onHandwritingReset?.invoke()
                clearCandidates()
            } else {
                onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_BACKSPACE)
            }
        }, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        rightCol.addView(makeExpandedRightAction("重输") {
            if (hasHandwritingCandidates || hasAssociativeCandidates) {
                hwCanvas.clearStrokes()
                onHandwritingReset?.invoke()
                clearCandidates()
            } else {
                onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_ESCAPE)
            }
        }, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        expandedFilterButton.apply {
            primaryColor = textPrimary
            secondaryColor = textSecondary
            accentColor = this@ZhuoKeyboardView.accentColor
            dividerColor = this@ZhuoKeyboardView.dividerColor
            setBackgroundColor(actionKeyBgColor)
            setOnClickListener {
                if (filterEnabled) {
                    expandedSingleCharOnly = !expandedSingleCharOnly
                    renderExpandedGrid()
                }
            }
        }
        rightCol.addView(expandedFilterButton, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        root.addView(rightCol, LayoutParams(dp(64), LayoutParams.MATCH_PARENT))
        return root
    }

    private fun makeExpandedRightAction(label: String, onClick: () -> Unit): Button {
        return Button(context).apply {
            text = label
            isAllCaps = false
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTextColor(textPrimary)
            background = hairlineCellBg(actionKeyBgColor, showRight = false, showBottom = true)
            setPadding(0, 0, 0, 0)
            setOnClickListener { onClick() }
        }
    }

    private fun renderExpandedGrid() {
        val showRail = layoutMode == "t9" && isComposing && lastT9Syllables.isNotEmpty()
        expandedRailScroll.visibility = if (showRail) View.VISIBLE else View.GONE
        if (showRail) {
            expandedT9SyllableColumn.removeAllViews()
            for (syl in lastT9Syllables) {
                val selected = syl == lastActiveT9Syllable
                val btn = Button(context).apply {
                    text = syl
                    isAllCaps = false
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                    setTextColor(if (selected) accentColor else textPrimary)
                    background = hairlineCellBg(if (selected) keyBgColor else barBgColor, showRight = true, showBottom = true)
                    setPadding(0, 0, 0, 0)
                    setOnClickListener { onFilterT9Syllable?.invoke(syl) }
                }
                expandedT9SyllableColumn.addView(btn, LayoutParams(LayoutParams.MATCH_PARENT, dp(44)))
            }
        }

        expandedGrid.removeAllViews()
        val allItems = onPeekCandidates?.invoke() ?: emptyList()
        val singleItems = allItems.filterIndexed { _, item -> item.text.length == 1 && item.comment != "英文" }
        val canFilter = singleItems.isNotEmpty() && singleItems.size < allItems.size
        if (!canFilter) expandedSingleCharOnly = false
        expandedFilterButton.filterEnabled = canFilter
        expandedFilterButton.singleCharOnly = expandedSingleCharOnly

        val indexedItems = allItems.mapIndexed { idx, item -> idx to item }.filter { (_, item) ->
            !expandedSingleCharOnly || (item.text.length == 1 && item.comment != "英文")
        }

        indexedItems.forEachIndexed { pos, (globalIdx, item) ->
            val showRight = pos % 4 != 3
            val btn = Button(context).apply {
                text = item.text
                isAllCaps = false
                setTextSize(TypedValue.COMPLEX_UNIT_SP, if (item.text.length >= 3) 14f else 17f)
                setTextColor(textPrimary)
                background = hairlineCellBg(keyBgColor, showRight = showRight, showBottom = true)
                setPadding(dp(2), 0, dp(2), 0)
                setOnClickListener {
                    overlayMode = OverlayMode.NONE
                    expandedSingleCharOnly = false
                    if (hasHandwritingCandidates || hasAssociativeCandidates) {
                        removeCallbacks(hwFadeRunnable)
                        hwCanvas.clearStrokes()
                        hasFadedPendingCommit = false
                        onHandwritingCommitAt?.invoke(globalIdx)
                    } else {
                        onSelectCandidateGlobal?.invoke(globalIdx)
                    }
                }
                setOnLongClickListener {
                    onSuppressCandidateGlobal?.invoke(globalIdx)
                    true
                }
            }
            val lp = GridLayout.LayoutParams().apply {
                width = 0
                height = dp(52)
                columnSpec = GridLayout.spec(GridLayout.UNDEFINED, 1f)
            }
            expandedGrid.addView(btn, lp)
        }
    }

    private fun renderT9Syllables(syllables: List<String>, active: String?) {
        t9SyllableColumn.removeAllViews()
        for (syl in syllables) {
            val selected = syl == active
            val btn = Button(context).apply {
                text = syl
                isAllCaps = false
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
                setTextColor(if (selected) Color.WHITE else textPrimary)
                background = roundedBg(if (selected) accentColor else keyBgColor, 6)
                setOnClickListener { onFilterT9Syllable?.invoke(syl) }
            }
            t9SyllableColumn.addView(btn, LayoutParams(LayoutParams.MATCH_PARENT, dp(32)).apply {
                bottomMargin = dp(4)
            })
        }
    }

    private fun buildQuickMenuDeck(): LinearLayout {
        val root = LinearLayout(context).apply { orientation = VERTICAL }
        val row1 = LinearLayout(context).apply { orientation = HORIZONTAL }
        row1.addView(makeKeyButton("中/英切换", false, 1f) { onToggleMode?.invoke() })
        row1.addView(makeKeyButton("简/繁切换", false, 1f) { onToggleCharset?.invoke() })
        row1.addView(makeKeyButton("符号大全", false, 1f) { setOverlay(OverlayMode.SYMBOLS) })
        root.addView(row1, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        val row2 = LinearLayout(context).apply { orientation = HORIZONTAL }
        row2.addView(makeKeyButton("拼音九键", false, 1f) { onToggleLayout?.invoke("t9") })
        row2.addView(makeKeyButton("拼音全键", false, 1f) { onToggleLayout?.invoke("qwerty") })
        row2.addView(makeKeyButton("手写输入", false, 1f) { onToggleLayout?.invoke("handwriting") })
        root.addView(row2, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))

        root.addView(makeOverlayReturnBar(), LayoutParams(LayoutParams.MATCH_PARENT, dp(42)))
        return root
    }

    private fun buildLayoutPickerDeck(): LinearLayout {
        val root = LinearLayout(context).apply { orientation = VERTICAL }
        val cards = LinearLayout(context).apply {
            orientation = HORIZONTAL
            setPadding(dp(8), dp(22), dp(8), dp(22))
        }
        cards.addView(makeKeyButton("拼音九键", false, 1f) { onToggleLayout?.invoke("t9") })
        cards.addView(makeKeyButton("拼音全键", false, 1f) { onToggleLayout?.invoke("qwerty") })
        cards.addView(makeKeyButton("手写输入", false, 1f) { onToggleLayout?.invoke("handwriting") })
        root.addView(cards, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        root.addView(makeOverlayReturnBar(), LayoutParams(LayoutParams.MATCH_PARENT, dp(42)))
        return root
    }

    private fun buildEmojiDeck(): LinearLayout {
        val root = LinearLayout(context).apply { orientation = VERTICAL }
        val grid = GridLayout(context).apply { columnCount = 7 }
        for (emoji in commonEmojis) {
            val btn = Button(context).apply {
                text = emoji
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 20f)
                background = roundedBg(Color.TRANSPARENT, 6)
                setPadding(0, 0, 0, 0)
                setOnClickListener { onDirectCommit?.invoke(emoji) }
            }
            val lp = GridLayout.LayoutParams().apply {
                width = 0
                height = dp(42)
                columnSpec = GridLayout.spec(GridLayout.UNDEFINED, 1f)
            }
            grid.addView(btn, lp)
        }
        val scroll = ScrollView(context).apply { addView(grid) }
        root.addView(scroll, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        root.addView(makeOverlayReturnBar(), LayoutParams(LayoutParams.MATCH_PARENT, dp(42)))
        return root
    }

    private fun buildVoiceDeck(): LinearLayout {
        val root = LinearLayout(context).apply {
            orientation = VERTICAL
            gravity = Gravity.CENTER_HORIZONTAL
        }
        val body = LinearLayout(context).apply {
            orientation = VERTICAL
            gravity = Gravity.CENTER
            setPadding(dp(16), dp(10), dp(16), dp(10))
        }
        val status = TextView(context).apply {
            text = "点击下方按钮开始语音输入"
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
            setTextColor(textPrimary)
            gravity = Gravity.CENTER
        }
        voiceStatusText = status
        body.addView(status, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        val actionBtn = Button(context).apply {
            text = "开始语音输入"
            isAllCaps = false
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTextColor(Color.WHITE)
            background = roundedBg(accentColor, 18)
            setPadding(dp(24), dp(8), dp(24), dp(8))
            setOnClickListener {
                if (isVoiceListening) onVoiceStop?.invoke() else onVoiceStart?.invoke()
            }
        }
        voiceActionButton = actionBtn
        body.addView(actionBtn, LayoutParams(LayoutParams.WRAP_CONTENT, dp(42)).apply {
            topMargin = dp(14)
        })
        root.addView(body, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        root.addView(makeOverlayReturnBar(), LayoutParams(LayoutParams.MATCH_PARENT, dp(42)))
        return root
    }

    private fun makeOverlayReturnBar(): Button {
        return Button(context).apply {
            text = "返回"
            isAllCaps = false
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
            setTextColor(textPrimary)
            background = roundedBg(actionKeyBgColor, 6)
            setOnClickListener { setOverlay(OverlayMode.NONE) }
        }
    }

    private fun buildQwertyDeck(): LinearLayout {
        val root = LinearLayout(context).apply { orientation = VERTICAL }
        val row1 = listOf("q", "w", "e", "r", "t", "y", "u", "i", "o", "p")
        val row2 = listOf("a", "s", "d", "f", "g", "h", "j", "k", "l")
        val row3 = listOf("z", "x", "c", "v", "b", "n", "m")

        root.addView(makeLetterRow(row1), rowLp())
        root.addView(makeLetterRow(row2).apply { setPadding(dp(12), 0, dp(12), 0) }, rowLp())

        val r3 = LinearLayout(context).apply { orientation = HORIZONTAL }
        r3.addView(makeKeyButton("Shift", true, 1.4f) {
            isShifted = !isShifted
            for (b in letterButtons) {
                b.text = if (isShifted) b.text.toString().uppercase() else b.text.toString().lowercase()
            }
        })
        for (ch in row3) {
            val btn = makeKeyButton(ch, false, 1f) {
                val out = if (isShifted) ch.uppercase() else ch
                isShifted = false
                for (b in letterButtons) b.text = b.text.toString().lowercase()
                onCharacterTap?.invoke(out)
            }
            letterButtons.add(btn)
            r3.addView(btn)
        }
        r3.addView(makeKeyButton("⌫", true, 1.4f) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_BACKSPACE)
        })
        root.addView(r3, rowLp())

        val r4 = LinearLayout(context).apply { orientation = HORIZONTAL }
        r4.addView(makeKeyButton("123", true, 1.3f) {
            setOverlay(OverlayMode.SYMBOLS)
        })
        r4.addView(makeKeyButton("，", true, 0.9f) { onCharacterTap?.invoke(",") })
        r4.addView(makeKeyButton("空格", false, 3.0f) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_SPACE)
        })
        r4.addView(makeKeyButton("。", true, 0.9f) { onCharacterTap?.invoke(".") })
        val langBtn = makeKeyButton("中/英", true, 1.2f) { onToggleMode?.invoke() }
        qwertyLangButton = langBtn
        r4.addView(langBtn)
        r4.addView(makeKeyButton("换行", true, 1.5f, accent = true) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_ENTER)
        })
        root.addView(r4, rowLp())
        return root
    }

    private fun makeLetterRow(letters: List<String>): LinearLayout {
        return LinearLayout(context).apply {
            orientation = HORIZONTAL
            for (ch in letters) {
                val btn = makeKeyButton(ch, false, 1f) {
                    val out = if (isShifted) ch.uppercase() else ch
                    isShifted = false
                    for (b in letterButtons) b.text = b.text.toString().lowercase()
                    onCharacterTap?.invoke(out)
                }
                letterButtons.add(btn)
                addView(btn)
            }
        }
    }

    private fun buildT9Deck(): LinearLayout {
        val root = LinearLayout(context).apply { orientation = HORIZONTAL }
        val railScroll = ScrollView(context).apply {
            t9SyllableColumn.orientation = VERTICAL
            addView(t9SyllableColumn)
        }
        root.addView(railScroll, LayoutParams(dp(54), LayoutParams.MATCH_PARENT))

        val center = LinearLayout(context).apply { orientation = VERTICAL }
        val rows = listOf(
            listOf("1 分词" to "1", "2 ABC" to "2", "3 DEF" to "3"),
            listOf("4 GHI" to "4", "5 JKL" to "5", "6 MNO" to "6"),
            listOf("7 PQRS" to "7", "8 TUV" to "8", "9 WXYZ" to "9")
        )
        for (row in rows) {
            val line = LinearLayout(context).apply { orientation = HORIZONTAL }
            for ((label, digit) in row) {
                line.addView(makeKeyButton(label, false, 1f) { onCharacterTap?.invoke(digit) })
            }
            center.addView(line, rowLp())
        }
        val bottom = LinearLayout(context).apply { orientation = HORIZONTAL }
        bottom.addView(makeKeyButton("123", true, 1f) {
            setOverlay(OverlayMode.SYMBOLS)
        })
        bottom.addView(makeKeyButton("空格", false, 1.8f) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_SPACE)
        })
        val langBtn = makeKeyButton("中/英", true, 1f) { onToggleMode?.invoke() }
        t9LangButton = langBtn
        bottom.addView(langBtn)
        center.addView(bottom, rowLp())
        root.addView(center, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

        val right = LinearLayout(context).apply { orientation = VERTICAL }
        right.addView(makeKeyButton("⌫", true, 1f) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_BACKSPACE)
        }, LayoutParams(dp(64), 0, 1f))
        right.addView(makeKeyButton("重输", true, 1f) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_ESCAPE)
        }, LayoutParams(dp(64), 0, 1f))
        right.addView(makeKeyButton("确定", true, 1f, accent = true) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_ENTER)
        }, LayoutParams(dp(64), 0, 1f))
        root.addView(right, LayoutParams(dp(64), LayoutParams.MATCH_PARENT))
        return root
    }

    private fun buildHandwritingDeck(): LinearLayout {
        val root = LinearLayout(context).apply { orientation = HORIZONTAL }

        val leftCol = LinearLayout(context).apply { orientation = VERTICAL }
        val punctList = listOf("，", "。", "？", "！", "、", "：", "…")
        val railCol = LinearLayout(context).apply { orientation = VERTICAL }
        for (p in punctList) {
            railCol.addView(
                Button(context).apply {
                    text = p
                    isAllCaps = false
                    setTextSize(TypedValue.COMPLEX_UNIT_SP, 14f)
                    setTextColor(textPrimary)
                    background = roundedBg(keyBgColor, 6)
                    setOnClickListener { commitPendingHandwritingThen(p) }
                },
                LayoutParams(LayoutParams.MATCH_PARENT, dp(30)).apply { bottomMargin = dp(3) }
            )
        }
        val railScroll = ScrollView(context).apply {
            background = roundedBg(actionKeyBgColor, 8)
            setPadding(dp(3), dp(3), dp(3), dp(3))
            addView(railCol)
        }
        leftCol.addView(railScroll, LayoutParams(LayoutParams.MATCH_PARENT, 0, 3f))
        leftCol.addView(makeKeyButton("符", true, 1f) {
            setOverlay(OverlayMode.SYMBOLS)
        }.apply {
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f).apply {
                setMargins(dp(2), dp(2), dp(2), dp(2))
            }
        })
        root.addView(leftCol, LayoutParams(dp(50), LayoutParams.MATCH_PARENT))

        val centerCol = LinearLayout(context).apply { orientation = VERTICAL }
        hwCanvas.background = roundedBg(keyBgColor, 10)
        hwCanvas.onStrokeBegan = {
            removeCallbacks(hwFadeRunnable)
            if (hasFadedPendingCommit && hasHandwritingCandidates) {
                hasFadedPendingCommit = false
                hasHandwritingCandidates = false
                onHandwritingCommitAt?.invoke(0)
            }
        }
        hwCanvas.onStrokesChanged = { strokes ->
            if (strokes.isNotEmpty()) {
                onHandwritingStrokes?.invoke(strokes)
                if (hwAutoCommitMs > 0) {
                    postDelayed(hwFadeRunnable, hwAutoCommitMs)
                }
            }
            syncHandwritingButtons()
        }
        centerCol.addView(hwCanvas, LayoutParams(LayoutParams.MATCH_PARENT, 0, 3f).apply {
            setMargins(dp(4), dp(2), dp(4), dp(2))
        })

        val bottomRow = LinearLayout(context).apply { orientation = HORIZONTAL }
        bottomRow.addView(makeKeyButton("123", true, 1f) {
            setOverlay(OverlayMode.SYMBOLS)
        })
        bottomRow.addView(makeKeyButton("空格", false, 2.4f) {
            if (hasHandwritingCandidates) {
                removeCallbacks(hwFadeRunnable)
                hwCanvas.clearStrokes()
                hasFadedPendingCommit = false
                onHandwritingCommitAt?.invoke(0)
            } else {
                hasAssociativeCandidates = false
                onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_SPACE)
            }
        })
        centerCol.addView(bottomRow, LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        root.addView(centerCol, LayoutParams(0, LayoutParams.MATCH_PARENT, 1f))

        val rightCol = LinearLayout(context).apply { orientation = VERTICAL }
        rightCol.addView(makeKeyButton("⌫", true, 1f) {
            removeCallbacks(hwFadeRunnable)
            if (hwCanvas.undoLastStroke()) {
                if (!hwCanvas.hasVisibleStrokes()) {
                    hasHandwritingCandidates = false
                    hasFadedPendingCommit = false
                    onHandwritingReset?.invoke()
                    clearCandidates()
                }
            } else if (hasHandwritingCandidates && hasFadedPendingCommit) {
                hasHandwritingCandidates = false
                hasFadedPendingCommit = false
                onHandwritingReset?.invoke()
                clearCandidates()
            } else {
                hasAssociativeCandidates = false
                onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_BACKSPACE)
            }
            syncHandwritingButtons()
        }.apply {
            layoutParams = LayoutParams(dp(60), 0, 1f).apply { setMargins(dp(2), dp(2), dp(2), dp(2)) }
        })
        val clearBtn = makeKeyButton("。", true, 1f) {
            removeCallbacks(hwFadeRunnable)
            if (hwCanvas.hasVisibleStrokes() || hasHandwritingCandidates || hasAssociativeCandidates) {
                hwCanvas.clearStrokes()
                hasHandwritingCandidates = false
                hasAssociativeCandidates = false
                hasFadedPendingCommit = false
                onHandwritingReset?.invoke()
                clearCandidates()
            } else {
                onDirectCommit?.invoke("。")
            }
            syncHandwritingButtons()
        }.apply {
            layoutParams = LayoutParams(dp(60), 0, 1f).apply { setMargins(dp(2), dp(2), dp(2), dp(2)) }
        }
        hwClearButton = clearBtn
        rightCol.addView(clearBtn)
        rightCol.addView(makeKeyButton("拼音", true, 1f) {
            onToggleLayout?.invoke("qwerty")
        }.apply {
            layoutParams = LayoutParams(dp(60), 0, 1f).apply { setMargins(dp(2), dp(2), dp(2), dp(2)) }
        })
        val confirmBtn = makeKeyButton("换行", true, 1f, accent = true) {
            if (hasHandwritingCandidates) {
                removeCallbacks(hwFadeRunnable)
                hwCanvas.clearStrokes()
                hasFadedPendingCommit = false
                onHandwritingCommitAt?.invoke(0)
            } else {
                hasAssociativeCandidates = false
                onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_ENTER)
            }
        }.apply {
            layoutParams = LayoutParams(dp(60), 0, 1f).apply { setMargins(dp(2), dp(2), dp(2), dp(2)) }
        }
        hwConfirmButton = confirmBtn
        rightCol.addView(confirmBtn)
        root.addView(rightCol, LayoutParams(dp(60), LayoutParams.MATCH_PARENT))
        return root
    }

    private fun commitPendingHandwritingThen(sym: String) {
        removeCallbacks(hwFadeRunnable)
        if (hasHandwritingCandidates) {
            hwCanvas.clearStrokes()
            hasFadedPendingCommit = false
            onHandwritingCommitAt?.invoke(0)
        }
        onDirectCommit?.invoke(sym)
    }

    private fun syncHandwritingButtons() {
        val active = hwCanvas.hasVisibleStrokes() || hasHandwritingCandidates
        hwClearButton?.text = if (active || hasAssociativeCandidates) "重写" else "。"
        hwConfirmButton?.text = if (hasHandwritingCandidates) "确定" else "换行"
    }

    private fun buildSymbolsDeck(): LinearLayout {
        val root = LinearLayout(context).apply { orientation = VERTICAL }
        val rows = listOf(
            listOf("1", "2", "3", "4", "5", "6", "7", "8", "9", "0"),
            listOf("，", "。", "？", "！", "：", "；", "“", "”", "（", "）"),
            listOf("@", "#", "%", "+", "-", "*", "/", "=", "_", "⌫")
        )
        for (row in rows) {
            val line = LinearLayout(context).apply { orientation = HORIZONTAL }
            for (sym in row) {
                if (sym == "⌫") {
                    line.addView(makeKeyButton("⌫", true, 1f) {
                        onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_BACKSPACE)
                    })
                } else {
                    line.addView(makeKeyButton(sym, false, 1f) { onDirectCommit?.invoke(sym) })
                }
            }
            root.addView(line, rowLp())
        }
        val bottom = LinearLayout(context).apply { orientation = HORIZONTAL }
        bottom.addView(makeKeyButton("返回", true, 1.5f) {
            setOverlay(OverlayMode.NONE)
        })
        bottom.addView(makeKeyButton("空格", false, 3f) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_SPACE)
        })
        bottom.addView(makeKeyButton("换行", true, 1.5f, accent = true) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_ENTER)
        })
        root.addView(bottom, rowLp())
        return root
    }

    private fun makeKeyButton(
        label: String,
        isAction: Boolean,
        weight: Float,
        accent: Boolean = false,
        onClick: () -> Unit
    ): Button {
        return Button(context).apply {
            text = label
            isAllCaps = false
            setTextSize(TypedValue.COMPLEX_UNIT_SP, if (label.length > 2) 12f else 16f)
            setTextColor(if (accent) Color.WHITE else textPrimary)
            background = roundedBg(
                when {
                    accent -> accentColor
                    isAction -> actionKeyBgColor
                    else -> keyBgColor
                },
                8
            )
            setPadding(dp(2), dp(2), dp(2), dp(2))
            layoutParams = LayoutParams(0, LayoutParams.MATCH_PARENT, weight).apply {
                setMargins(dp(2), dp(2), dp(2), dp(2))
            }
            setOnClickListener { onClick() }
        }
    }

    private fun rowLp() = LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f)

    private fun roundedBg(color: Int, radiusDp: Int): GradientDrawable {
        return GradientDrawable().apply {
            setColor(color)
            cornerRadius = dp(radiusDp).toFloat()
        }
    }

    private fun hairlineCellBg(fillColor: Int, showRight: Boolean, showBottom: Boolean): LayerDrawable {
        val borderLayer = GradientDrawable().apply { setColor(dividerColor) }
        val fillLayer = GradientDrawable().apply { setColor(fillColor) }
        val layers = LayerDrawable(arrayOf(borderLayer, fillLayer))
        val px = 1
        layers.setLayerInset(1, 0, 0, if (showRight) px else 0, if (showBottom) px else 0)
        return layers
    }

    private fun dp(value: Int): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics
        ).toInt()
    }
}
