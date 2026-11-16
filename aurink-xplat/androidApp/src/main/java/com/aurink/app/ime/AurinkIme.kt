package com.aurink.app.ime

import android.Manifest
import android.content.pm.PackageManager
import android.inputmethodservice.InputMethodService
import android.view.View
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.core.content.ContextCompat
import com.aurink.app.AurinkServices
import com.aurink.core.asr.EnergyGate
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The Aurink keyboard: one big microphone button. Tap to start, tap to stop;
 * the take runs through DictationPipeline and the final text is committed at
 * the cursor. Everything runs on-device.
 *
 * Intentionally plain views (no Compose): an IME view should be small,
 * cold-start fast, and dependency-light.
 */
class AurinkIme : InputMethodService() {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val recorder = AudioRecorder()
    private var recording = false
    private var busy = false

    private lateinit var micButton: Button
    private lateinit var status: TextView

    override fun onCreateInputView(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(24, 24, 24, 32)
        }
        status = TextView(this).apply {
            text = "點一下開始說話,再點一下完成"
            textSize = 14f
        }
        micButton = Button(this).apply {
            text = "🎙"
            textSize = 32f
            setOnClickListener { toggle() }
        }
        root.addView(status)
        root.addView(
            micButton,
            LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 320),
        )
        return root
    }

    private fun toggle() {
        if (busy) return
        if (!recording) {
            if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
                status.text = "請先在 Aurink app 允許麥克風權限"
                return
            }
            if (!AurinkServices.asrReady.value) {
                status.text = "尚未下載語音模型,請開啟 Aurink app"
                return
            }
            try {
                recorder.start()
            } catch (e: Exception) {
                status.text = "無法開始錄音:${e.message}"
                return
            }
            recording = true
            micButton.text = "■"
            status.text = "聆聽中…再點一下完成"
        } else {
            recording = false
            micButton.text = "🎙"
            val samples = recorder.stop()
            if (samples == null || samples.size < EnergyGate.FRAME * EnergyGate.MIN_SPEECH_FRAMES) {
                status.text = "錄音太短"
                return
            }
            busy = true
            status.text = "辨識中…"
            scope.launch {
                val outcome = AurinkServices.pipeline().runOnce(samples)
                withContext(Dispatchers.Main) {
                    if (outcome == null) {
                        status.text = "沒有聽到內容"
                    } else {
                        currentInputConnection?.commitText(outcome.text, 1)
                        status.text = outcome.caveat ?: "已輸入"
                    }
                    busy = false
                }
            }
        }
    }

    override fun onDestroy() {
        recording = false
        recorder.stop()
        scope.cancel()
        super.onDestroy()
    }
}
