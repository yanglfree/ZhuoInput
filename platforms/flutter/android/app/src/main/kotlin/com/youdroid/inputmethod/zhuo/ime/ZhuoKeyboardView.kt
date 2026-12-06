package com.youdroid.inputmethod.zhuo.ime

import android.content.Context
import android.graphics.Color
import android.graphics.drawable.GradientDrawable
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
    var onHideRequested: (() -> Unit)? = null
    var onHandwritingStrokes: ((List<List<HandwritingCanvasView.PointF2>>) -> Unit)? = null
    var onHandwritingCommitAt: ((Int) -> Unit)? = null
    var onHandwritingReset: (() -> Unit)? = null

    private var layoutMode = "qwerty" // "qwerty" | "t9" | "handwriting"
    private var showSymbols = false
    private var showExpanded = false
    private var isShifted = false
    private var isChineseMode = true
    private var isTraditional = false
    private var hasHandwritingCandidates = false
    private var hasAssociativeCandidates = false
    private var hasFadedPendingCommit = false
    private var hwAutoCommitMs = 950L
    private var hwStrokeWidthDp = 5f
    private var hwInkColorName = "theme"
    private var hwClearButton: Button? = null
    private var hwConfirmButton: Button? = null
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

    private val preeditLabel = TextView(context)
    private val candidateStrip = LinearLayout(context)
    private val deckContainer = FrameLayout(context)
    private val qwertyView: LinearLayout
    private val t9View: LinearLayout
    private val handwritingView: LinearLayout
    private val hwCanvas = HandwritingCanvasView(context)
    private val t9SyllableColumn = LinearLayout(context)
    private val symbolsView: LinearLayout
    private val expandedGrid = GridLayout(context)
    private val expandedScroll = ScrollView(context)
    private val letterButtons = mutableListOf<Button>()

    init {
        orientation = VERTICAL
        setPadding(dp(4), dp(4), dp(4), dp(6))
        setBackgroundColor(bgColor)

        preeditLabel.apply {
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setTextColor(accentColor)
            setPadding(dp(8), dp(2), dp(8), dp(2))
            visibility = View.GONE
        }
        addView(preeditLabel, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT))

        val barScroll = HorizontalScrollView(context).apply {
            isHorizontalScrollBarEnabled = false
            setBackgroundColor(barBgColor)
        }
        candidateStrip.apply {
            orientation = HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(6), dp(4), dp(6), dp(4))
        }
        barScroll.addView(candidateStrip)
        addView(barScroll, LayoutParams(LayoutParams.MATCH_PARENT, dp(44)))

        qwertyView = buildQwertyDeck()
        t9View = buildT9Deck()
        handwritingView = buildHandwritingDeck()
        symbolsView = buildSymbolsDeck()

        expandedGrid.columnCount = 4
        expandedScroll.addView(expandedGrid)

        deckContainer.addView(qwertyView)
        deckContainer.addView(t9View)
        deckContainer.addView(handwritingView)
        deckContainer.addView(symbolsView)
        deckContainer.addView(expandedScroll)
        addView(deckContainer, LayoutParams(LayoutParams.MATCH_PARENT, dp(208)))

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
            }
            "sogou_blue" -> {
                bgColor = Color.parseColor("#E7EFFA")
                barBgColor = Color.parseColor("#F5F9FF")
                keyBgColor = Color.WHITE
                actionKeyBgColor = Color.parseColor("#CEDCF0")
                accentColor = Color.parseColor("#0A6CFF")
                textPrimary = Color.parseColor("#0F213A")
            }
            "warm_paper" -> {
                bgColor = Color.parseColor("#EBE4D8")
                barBgColor = Color.parseColor("#F7F2E8")
                keyBgColor = Color.parseColor("#FFFCF5")
                actionKeyBgColor = Color.parseColor("#D8CEBC")
                accentColor = Color.parseColor("#B45309")
                textPrimary = Color.parseColor("#2C2217")
            }
            else -> {
                bgColor = Color.parseColor("#D6DAE2")
                barBgColor = Color.parseColor("#ECEFF4")
                keyBgColor = Color.WHITE
                actionKeyBgColor = Color.parseColor("#BDC4D0")
                accentColor = Color.parseColor("#2563EB")
                textPrimary = Color.parseColor("#141820")
            }
        }
        setBackgroundColor(bgColor)
        preeditLabel.setTextColor(accentColor)
        applyHandwritingCanvasStyle()
    }

    fun applyHandwritingConfig(strokeWidthDp: Float, autoCommitMs: Long, inkColorName: String) {
        hwStrokeWidthDp = strokeWidthDp.coerceIn(3f, 9f)
        hwAutoCommitMs = autoCommitMs.coerceIn(0L, 2000L)
        hwInkColorName = inkColorName
        applyHandwritingCanvasStyle()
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
        showSymbols = false
        showExpanded = false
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
        showExpanded = false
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
        hasHandwritingCandidates = handwritingMode && outcome.candidates.isNotEmpty()
        hasAssociativeCandidates = associativeMode && outcome.candidates.isNotEmpty()
        if (outcome.preeditText.isNotEmpty()) {
            preeditLabel.text = outcome.preeditText
            preeditLabel.visibility = View.VISIBLE
            renderCandidates(outcome)
        } else if (outcome.candidates.isNotEmpty()) {
            preeditLabel.visibility = View.GONE
            renderCandidates(outcome)
        } else {
            preeditLabel.visibility = View.GONE
            showExpanded = false
            renderToolbar()
        }
        renderT9Syllables(t9Syllables, activeT9Syllable)
        syncHandwritingButtons()
        syncDeckVisibility()
    }

    private fun syncDeckVisibility() {
        qwertyView.visibility = if (!showSymbols && !showExpanded && layoutMode == "qwerty") View.VISIBLE else View.GONE
        t9View.visibility = if (!showSymbols && !showExpanded && layoutMode == "t9") View.VISIBLE else View.GONE
        handwritingView.visibility = if (!showSymbols && !showExpanded && layoutMode == "handwriting") View.VISIBLE else View.GONE
        symbolsView.visibility = if (showSymbols && !showExpanded) View.VISIBLE else View.GONE
        expandedScroll.visibility = if (showExpanded) View.VISIBLE else View.GONE
    }

    private fun renderToolbar() {
        candidateStrip.removeAllViews()
        candidateStrip.addView(chipBtn(if (isChineseMode) "中" else "英") { onToggleMode?.invoke() })
        candidateStrip.addView(chipBtn(if (isTraditional) "繁" else "简") { onToggleCharset?.invoke() })
        if (layoutMode != "t9") {
            candidateStrip.addView(chipBtn("9键") { onToggleLayout?.invoke("t9") })
        }
        if (layoutMode != "qwerty") {
            candidateStrip.addView(chipBtn("26键") { onToggleLayout?.invoke("qwerty") })
        }
        if (layoutMode != "handwriting") {
            candidateStrip.addView(chipBtn("手写") { onToggleLayout?.invoke("handwriting") })
        }
        candidateStrip.addView(chipBtn("收起") { onHideRequested?.invoke() })
    }

    private fun renderCandidates(outcome: AndroidKeyOutcome) {
        candidateStrip.removeAllViews()
        outcome.candidates.forEachIndexed { idx, item ->
            val display = if (item.comment.isNotEmpty()) "${item.text} ${item.comment}" else item.text
            val btn = Button(context).apply {
                text = display
                isAllCaps = false
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
                val highlighted = idx == outcome.highlightedIndex
                setTextColor(if (highlighted) Color.WHITE else textPrimary)
                background = roundedBg(if (highlighted) accentColor else keyBgColor, 8)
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
            candidateStrip.addView(btn, MarginLayoutParams(LayoutParams.WRAP_CONTENT, dp(34)).apply {
                rightMargin = dp(6)
            })
        }
        candidateStrip.addView(chipBtn(if (showExpanded) "收起" else "更多") {
            showExpanded = !showExpanded
            if (showExpanded) renderExpandedGrid()
            syncDeckVisibility()
        })
    }

    private fun renderExpandedGrid() {
        expandedGrid.removeAllViews()
        val items = onPeekCandidates?.invoke() ?: emptyList()
        items.forEachIndexed { idx, item ->
            val btn = Button(context).apply {
                text = item.text
                isAllCaps = false
                setTextSize(TypedValue.COMPLEX_UNIT_SP, 15f)
                setTextColor(textPrimary)
                background = roundedBg(keyBgColor, 8)
                setOnClickListener {
                    showExpanded = false
                    if (hasHandwritingCandidates || hasAssociativeCandidates) {
                        removeCallbacks(hwFadeRunnable)
                        hwCanvas.clearStrokes()
                        hasFadedPendingCommit = false
                        onHandwritingCommitAt?.invoke(idx)
                    } else {
                        onSelectCandidateGlobal?.invoke(idx)
                    }
                }
                setOnLongClickListener {
                    showExpanded = false
                    onSuppressCandidateGlobal?.invoke(idx)
                    true
                }
            }
            val lp = GridLayout.LayoutParams().apply {
                width = 0
                height = dp(40)
                columnSpec = GridLayout.spec(GridLayout.UNDEFINED, 1f)
                setMargins(dp(3), dp(3), dp(3), dp(3))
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
        r4.addView(makeKeyButton("123", true, 1.4f) {
            showSymbols = true
            syncDeckVisibility()
        })
        r4.addView(makeKeyButton("，", true, 1.0f) { onCharacterTap?.invoke(",") })
        r4.addView(makeKeyButton("卓输入法", false, 3.6f) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_SPACE)
        })
        r4.addView(makeKeyButton("。", true, 1.0f) { onCharacterTap?.invoke(".") })
        r4.addView(makeKeyButton("完成", true, 1.6f, accent = true) {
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
            showSymbols = true
            syncDeckVisibility()
        })
        bottom.addView(makeKeyButton("空格", false, 2f) {
            onMobileKeyTap?.invoke(ZhuoNativeBridge.KEY_SPACE)
        })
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

        // Left column: punctuation rail + 符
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
            showSymbols = true
            syncDeckVisibility()
        }.apply {
            layoutParams = LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f).apply {
                setMargins(dp(2), dp(2), dp(2), dp(2))
            }
        })
        root.addView(leftCol, LayoutParams(dp(50), LayoutParams.MATCH_PARENT))

        // Center column: HandwritingCanvasView + bottom (123 | 空格)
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
            showSymbols = true
            syncDeckVisibility()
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

        // Right column: ⌫ | 重写/。 | 拼音 | 确定/换行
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
            showSymbols = false
            syncDeckVisibility()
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

    private fun chipBtn(label: String, onClick: () -> Unit): Button {
        return Button(context).apply {
            text = label
            isAllCaps = false
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
            setTextColor(textPrimary)
            background = roundedBg(keyBgColor, 14)
            setPadding(dp(10), dp(2), dp(10), dp(2))
            layoutParams = MarginLayoutParams(LayoutParams.WRAP_CONTENT, dp(32)).apply {
                rightMargin = dp(6)
            }
            setOnClickListener { onClick() }
        }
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

    private fun dp(value: Int): Int {
        return TypedValue.applyDimension(
            TypedValue.COMPLEX_UNIT_DIP,
            value.toFloat(),
            resources.displayMetrics
        ).toInt()
    }
}
