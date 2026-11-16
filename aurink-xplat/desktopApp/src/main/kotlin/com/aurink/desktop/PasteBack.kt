package com.aurink.desktop

import java.awt.Robot
import java.awt.Toolkit
import java.awt.datatransfer.StringSelection
import java.awt.event.KeyEvent

/**
 * Types the final text at the cursor of whatever app is focused: put it on
 * the clipboard, then send Ctrl+V (Cmd+V does not exist on Windows/Linux).
 * The user's previous clipboard is restored after a short delay.
 */
object PasteBack {

    fun paste(text: String) {
        val clipboard = Toolkit.getDefaultToolkit().systemClipboard
        val previous = try {
            clipboard.getData(java.awt.datatransfer.DataFlavor.stringFlavor) as? String
        } catch (e: Exception) {
            null
        }
        clipboard.setContents(StringSelection(text), null)
        // The OS needs a beat to publish the clipboard before the paste lands.
        Thread.sleep(60)
        val robot = Robot()
        robot.keyPress(KeyEvent.VK_CONTROL)
        robot.keyPress(KeyEvent.VK_V)
        robot.keyRelease(KeyEvent.VK_V)
        robot.keyRelease(KeyEvent.VK_CONTROL)
        Thread {
            Thread.sleep(1500)
            if (previous != null) clipboard.setContents(StringSelection(previous), null)
        }.apply { isDaemon = true }.start()
    }
}
