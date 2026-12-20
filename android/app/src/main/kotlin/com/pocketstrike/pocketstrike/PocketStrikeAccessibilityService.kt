package com.pocketstrike.pocketstrike

import android.accessibilityservice.AccessibilityService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

/**
 * Lets the agent read the screen of other apps as a short numbered list and
 * tap, type, scroll and press system buttons.
 *
 * It never acts on its own: every call comes from an agent tool. Password
 * fields are never read and never typed into. After any action the numbered
 * list is invalidated, so the agent must read the screen again before the next
 * action. A returned "ok" only means Android accepted the action, not that the
 * other app did what was intended.
 */
class PocketStrikeAccessibilityService : AccessibilityService() {

    companion object {
        @Volatile
        var instance: PocketStrikeAccessibilityService? = null

        private const val MAX_ELEMENTS = 40
        private const val MAX_LABEL = 60
        private const val MAX_DEPTH = 40

        fun isEnabledInSettings(context: Context): Boolean {
            val enabled = Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
            ) ?: return false
            val expected = ComponentName(context, PocketStrikeAccessibilityService::class.java)
            return enabled.split(':').any { ComponentName.unflattenFromString(it) == expected }
        }
    }

    private var nodes: List<AccessibilityNodeInfo> = emptyList()
    private var snapshotValid = false

    @Volatile
    var lastChangeMillis: Long = 0
        private set

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
    }

    override fun onUnbind(intent: Intent?): Boolean {
        if (instance === this) instance = null
        clearNodes()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        if (instance === this) instance = null
        clearNodes()
        super.onDestroy()
    }

    override fun onInterrupt() {}

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event != null) lastChangeMillis = System.currentTimeMillis()
    }

    // ---- Reading ----------------------------------------------------------

    fun readScreen(): Map<String, Any?> {
        val root = rootInActiveWindow
            ?: return fail("No screen content is available right now. Try again in a moment.")
        clearNodes()
        val kept = ArrayList<AccessibilityNodeInfo>()
        val lines = ArrayList<String>()
        collect(root, kept, lines, 0)
        val packageName = root.packageName?.toString() ?: ""
        recycle(root, kept)
        nodes = kept
        snapshotValid = true
        return mapOf(
            "ok" to true,
            "package" to packageName,
            "count" to kept.size,
            "truncated" to (kept.size >= MAX_ELEMENTS),
            "text" to lines.joinToString("\n")
        )
    }

    private fun collect(
        node: AccessibilityNodeInfo,
        kept: MutableList<AccessibilityNodeInfo>,
        lines: MutableList<String>,
        depth: Int
    ) {
        if (depth > MAX_DEPTH || kept.size >= MAX_ELEMENTS) return
        var keep = false
        if (node.isVisibleToUser) {
            val line = describe(node, kept.size + 1)
            if (line != null) {
                kept.add(node)
                lines.add(line)
                keep = true
            }
        }
        for (i in 0 until node.childCount) {
            if (kept.size >= MAX_ELEMENTS) break
            val child = node.getChild(i) ?: continue
            collect(child, kept, lines, depth + 1)
        }
        if (!keep && depth > 0) recycleNode(node)
    }

    private fun describe(node: AccessibilityNodeInfo, index: Int): String? {
        val text = node.text?.toString()?.trim().orEmpty()
        val desc = node.contentDescription?.toString()?.trim().orEmpty()
        val interactive = node.isClickable || node.isEditable ||
            node.isScrollable || node.isCheckable
        if (!interactive && text.isEmpty() && desc.isEmpty()) return null

        val label = if (node.isPassword) {
            ""
        } else {
            (text.ifEmpty { desc }).replace(Regex("\\s+"), " ").take(MAX_LABEL)
        }
        val flags = ArrayList<String>()
        if (node.isPassword) flags.add("password field, hidden")
        if (node.isClickable) flags.add("tap")
        if (node.isScrollable) flags.add("scroll")
        if (node.isCheckable) flags.add(if (node.isChecked) "checked" else "unchecked")
        if (node.isFocused) flags.add("focused")

        val sb = StringBuilder()
        sb.append('[').append(index).append("] ").append(roleOf(node))
        if (label.isNotEmpty()) sb.append(" \"").append(label.replace("\"", "'")).append('"')
        if (flags.isNotEmpty()) sb.append(" (").append(flags.joinToString(", ")).append(')')
        return sb.toString()
    }

    private fun roleOf(node: AccessibilityNodeInfo): String {
        val cls = node.className?.toString().orEmpty().substringAfterLast('.')
        return when {
            node.isEditable -> "input"
            cls.contains("Button", true) -> "button"
            cls.contains("Switch", true) || cls.contains("Toggle", true) -> "switch"
            cls.contains("CheckBox", true) -> "checkbox"
            cls.contains("Image", true) -> "image"
            cls.contains("TextView", true) -> "text"
            node.isClickable -> "clickable"
            node.isScrollable -> "scrollable"
            else -> "view"
        }
    }

    /** Which app is in front and how long the screen has been quiet. */
    fun screenInfo(): Map<String, Any?> {
        val root = rootInActiveWindow
        val packageName = root?.packageName?.toString() ?: ""
        if (root != null) recycleNode(root)
        val since = if (lastChangeMillis == 0L) {
            Long.MAX_VALUE / 4
        } else {
            System.currentTimeMillis() - lastChangeMillis
        }
        return mapOf("ok" to true, "package" to packageName, "sinceChangeMs" to since)
    }

    /** Drops the stored screen so no element can be acted on. */
    fun forget(): Map<String, Any?> {
        clearNodes()
        return mapOf("ok" to true)
    }

    // ---- Acting -----------------------------------------------------------

    fun tap(index: Int): Map<String, Any?> {
        val node = nodeFor(index) ?: return staleOrMissing(index)
        var target: AccessibilityNodeInfo? = node
        var hops = 0
        while (target != null && !target.isClickable && hops < 6) {
            target = target.parent
            hops++
        }
        if (target == null || !target.isClickable) {
            return fail("Element $index is not tappable.")
        }
        val label = labelOf(node)
        return if (target.performAction(AccessibilityNodeInfo.ACTION_CLICK)) {
            invalidate()
            mapOf("ok" to true, "label" to label)
        } else {
            fail("Android refused the tap on element $index.")
        }
    }

    fun typeText(index: Int?, text: String, append: Boolean): Map<String, Any?> {
        val node: AccessibilityNodeInfo = if (index != null) {
            nodeFor(index) ?: return staleOrMissing(index)
        } else {
            rootInActiveWindow?.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)
                ?: return fail("No text field is focused. Pass the element number of a text field.")
        }
        if (!node.isEditable) return fail("That element is not a text field.")
        if (node.isPassword) return fail("Refusing to type into a password field.")
        val showingHint = Build.VERSION.SDK_INT >= 26 && node.isShowingHintText
        val current = if (append && !showingHint) node.text?.toString().orEmpty() else ""
        val args = Bundle().apply {
            putCharSequence(
                AccessibilityNodeInfo.ACTION_ARGUMENT_SET_TEXT_CHARSEQUENCE,
                current + text
            )
        }
        return if (node.performAction(AccessibilityNodeInfo.ACTION_SET_TEXT, args)) {
            invalidate()
            mapOf("ok" to true)
        } else {
            fail("Android refused to enter the text.")
        }
    }

    fun scroll(index: Int?, forward: Boolean): Map<String, Any?> {
        val start: AccessibilityNodeInfo = if (index != null) {
            nodeFor(index) ?: return staleOrMissing(index)
        } else {
            if (!snapshotValid) return fail(STALE)
            nodes.firstOrNull { it.isScrollable }
                ?: return fail("Nothing on this screen can scroll.")
        }
        var target: AccessibilityNodeInfo? = start
        var hops = 0
        while (target != null && !target.isScrollable && hops < 6) {
            target = target.parent
            hops++
        }
        if (target == null || !target.isScrollable) {
            return fail("That element cannot scroll.")
        }
        val action = if (forward) {
            AccessibilityNodeInfo.ACTION_SCROLL_FORWARD
        } else {
            AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD
        }
        return if (target.performAction(action)) {
            invalidate()
            mapOf("ok" to true)
        } else {
            fail("It is already at the end, or Android refused to scroll.")
        }
    }

    fun press(button: String): Map<String, Any?> {
        val action = when (button) {
            "back" -> GLOBAL_ACTION_BACK
            "home" -> GLOBAL_ACTION_HOME
            "recents" -> GLOBAL_ACTION_RECENTS
            "notifications" -> GLOBAL_ACTION_NOTIFICATIONS
            else -> return fail("Unknown button '$button'.")
        }
        return if (performGlobalAction(action)) {
            invalidate()
            mapOf("ok" to true)
        } else {
            fail("Android refused the $button button.")
        }
    }

    // ---- Helpers ----------------------------------------------------------

    private val STALE =
        "The screen changed since it was last read. Call read_screen again first."

    private fun staleOrMissing(index: Int): Map<String, Any?> = when {
        !snapshotValid -> fail(STALE)
        index < 1 || index > nodes.size ->
            fail("There is no element $index; the last read had ${nodes.size} elements.")
        else ->
            fail("Element $index changed or disappeared since the last read. Call read_screen again.")
    }

    private fun nodeFor(index: Int): AccessibilityNodeInfo? {
        if (!snapshotValid) return null
        val node = nodes.getOrNull(index - 1) ?: return null
        return if (node.refresh()) node else null
    }

    private fun labelOf(node: AccessibilityNodeInfo): String {
        if (node.isPassword) return ""
        val text = node.text?.toString()?.trim().orEmpty()
        val desc = node.contentDescription?.toString()?.trim().orEmpty()
        return text.ifEmpty { desc }.replace(Regex("\\s+"), " ").take(MAX_LABEL)
    }

    private fun invalidate() {
        snapshotValid = false
    }

    private fun clearNodes() {
        for (node in nodes) recycleNode(node)
        nodes = emptyList()
        snapshotValid = false
    }

    private fun recycle(root: AccessibilityNodeInfo, kept: List<AccessibilityNodeInfo>) {
        if (kept.none { it === root }) recycleNode(root)
    }

    @Suppress("DEPRECATION")
    private fun recycleNode(node: AccessibilityNodeInfo) {
        try {
            node.recycle()
        } catch (_: Exception) {
        }
    }

    private fun fail(message: String): Map<String, Any?> =
        mapOf("ok" to false, "error" to message)
}
