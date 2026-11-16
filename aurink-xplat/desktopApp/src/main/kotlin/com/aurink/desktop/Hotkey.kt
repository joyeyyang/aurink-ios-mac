package com.aurink.desktop

import com.sun.jna.Library
import com.sun.jna.Native
import com.sun.jna.Pointer
import com.sun.jna.platform.win32.Kernel32
import com.sun.jna.platform.win32.User32
import com.sun.jna.platform.win32.WinDef
import com.sun.jna.platform.win32.WinUser

/** System-wide hotkey, toggling dictation. Default: Alt+Shift+Space. */
interface GlobalHotkey {
    fun start()
    fun stop()

    companion object {
        const val DEFAULT_VK = WinUser.VK_SPACE
        const val DEFAULT_MODS = WinUser.MOD_ALT or WinUser.MOD_SHIFT

        fun create(onToggle: () -> Unit): GlobalHotkey {
            val os = System.getProperty("os.name").lowercase()
            return when {
                os.contains("win") -> WindowsHotkey(onToggle, DEFAULT_VK, DEFAULT_MODS)
                else -> X11Hotkey(onToggle)
            }
        }
    }
}

/** Windows: RegisterHotKey on a daemon thread pumping its message queue. */
class WindowsHotkey(
    private val onToggle: () -> Unit,
    private val vk: Int,
    private val mods: Int,
) : GlobalHotkey {

    private var thread: Thread? = null
    @Volatile private var running = false

    override fun start() {
        if (thread != null) return
        running = true
        thread = Thread {
            val user32 = User32.INSTANCE
            if (!user32.RegisterHotKey(null, HOTKEY_ID, mods, vk)) {
                System.err.println("aurink: RegisterHotKey failed (${Kernel32.INSTANCE.GetLastError()})")
                return@Thread
            }
            val msg = WinUser.MSG()
            while (running) {
                if (user32.PeekMessage(msg, null, 0, 0, 1) &&
                    msg.message == WinUser.WM_HOTKEY && msg.wParam.toInt() == HOTKEY_ID
                ) {
                    onToggle()
                }
                Thread.sleep(25)
            }
            user32.UnregisterHotKey(null, HOTKEY_ID)
        }.also { it.isDaemon = true; it.name = "aurink-hotkey"; it.start() }
    }

    override fun stop() {
        running = false
        thread = null
    }

    private companion object {
        const val HOTKEY_ID = 0xA51
    }
}

/**
 * X11: XGrabKey on the root window. Works on X11 and XWayland sessions
 * (XWayland only sees the hotkey while an X client has focus; a native
 * Wayland session cannot do global hotkeys without the compositor portal —
 * see README).
 */
class X11Hotkey(private val onToggle: () -> Unit) : GlobalHotkey {

    private interface XLib : Library {
        fun XOpenDisplay(name: String?): Pointer?
        fun XDefaultRootWindow(display: Pointer): Long
        fun XKeysymToKeycode(display: Pointer, keysym: Long): Int
        fun XGrabKey(display: Pointer, keycode: Int, modifiers: Int, root: Long, ownerEvents: Int, pointerMode: Int, keyboardMode: Int): Int
        fun XUngrabKey(display: Pointer, keycode: Int, modifiers: Int, root: Long): Int
        fun XPending(display: Pointer): Int
        fun XNextEvent(display: Pointer, event: LongArray): Int
        fun XCloseDisplay(display: Pointer): Int
    }

    private var thread: Thread? = null
    @Volatile private var running = false

    override fun start() {
        if (thread != null) return
        running = true
        thread = Thread {
            val x = Native.load("X11", XLib::class.java)
            val display = x.XOpenDisplay(null) ?: run {
                System.err.println("aurink: cannot open X display (Wayland session?); hotkey disabled")
                return@Thread
            }
            val root = x.XDefaultRootWindow(display)
            val keycode = x.XKeysymToKeycode(display, XK_SPACE)
            for (m in listOf(GRAB_MODS, GRAB_MODS or 2, GRAB_MODS or 16, GRAB_MODS or 18)) {
                // Caps/Num lock variants so the hotkey still fires with locks on.
                x.XGrabKey(display, keycode, m, root, 1, 1, 1)
            }
            val event = LongArray(24)
            while (running) {
                if (x.XPending(display) > 0) {
                    x.XNextEvent(display, event)
                    if (event[0].toInt() == 2) onToggle() // KeyPress
                } else {
                    Thread.sleep(25)
                }
            }
            for (m in listOf(GRAB_MODS, GRAB_MODS or 2, GRAB_MODS or 16, GRAB_MODS or 18)) {
                x.XUngrabKey(display, keycode, m, root)
            }
            x.XCloseDisplay(display)
        }.also { it.isDaemon = true; it.name = "aurink-hotkey"; it.start() }
    }

    override fun stop() {
        running = false
        thread = null
    }

    private companion object {
        const val XK_SPACE = 0x020L
        const val GRAB_MODS = 1 or 8 // ShiftMask | Mod1Mask (Alt)
    }
}
