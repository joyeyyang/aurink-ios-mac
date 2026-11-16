package com.aurink.desktop

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.application
import com.aurink.core.store.ModelCatalog
import com.aurink.core.store.ModelStatus
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch

fun main() {
    DesktopServices.refreshModelState()
    DesktopServices.startHotkey()
    DesktopServices.link // start the phone-link server
    application {
        Window(onCloseRequest = ::exitApplication, title = "Aurink") {
            MaterialTheme {
                App()
            }
        }
    }
}

@Composable
fun App() {
    val recording by DesktopServices.recording.collectAsState()
    val busy by DesktopServices.busy.collectAsState()
    val asrReady by DesktopServices.asrReady.collectAsState()
    val scope = CoroutineScope(Dispatchers.Default)

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Text("Aurink", style = MaterialTheme.typography.headlineMedium)
            Text(
                when {
                    recording -> "錄音中…再按一次熱鍵結束"
                    busy -> "處理中…"
                    asrReady -> "熱鍵 Alt+Shift+Space:按一下開始,再按一下輸入"
                    else -> "請先下載語音模型"
                },
                style = MaterialTheme.typography.bodyMedium,
            )
        }

        item {
            Button(
                onClick = { DesktopServices.toggleDictation() },
                enabled = asrReady && !busy,
            ) {
                Text(if (recording) "停止並輸入" else "開始錄音")
            }
        }

        item { HorizontalDivider() }

        item { Text("模型", style = MaterialTheme.typography.titleMedium) }
        items(ModelCatalog.all) { spec ->
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                val status = DesktopServices.models.status(of = spec)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    Text(spec.name)
                    when (status) {
                        ModelStatus.Ready -> Text("已就緒")
                        is ModelStatus.Downloading -> Text("下載中…")
                        is ModelStatus.Verifying -> Text("驗證中…")
                        is ModelStatus.Failed -> Text("失敗:${status.message}")
                        else -> Button(onClick = {
                            scope.launch {
                                DesktopServices.models.download(spec)
                                DesktopServices.refreshModelState()
                            }
                        }) { Text("下載") }
                    }
                }
                if (status is ModelStatus.Downloading) {
                    LinearProgressIndicator(
                        progress = { status.progress.toFloat() },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }

        item { HorizontalDivider() }

        item { Text("設定", style = MaterialTheme.typography.titleMedium) }
        item {
            SettingSwitch("語音轉文字 (whisper.cpp)", true, enabled = false) {}
            SettingSwitch("模型潤飾", DesktopServices.settings.polishWithModel) {
                DesktopServices.settings.polishWithModel = it
            }
            SettingSwitch("關鍵字校正", DesktopServices.settings.keywordCorrection) {
                DesktopServices.settings.keywordCorrection = it
            }
            SettingSwitch("關鍵字提示注入", DesktopServices.settings.keywordInjection) {
                DesktopServices.settings.keywordInjection = it
            }
        }

        item {
            var kw by remember { mutableStateOf(DesktopServices.settings.keywords) }
            OutlinedTextField(
                value = kw,
                onValueChange = {
                    kw = it
                    DesktopServices.settings.keywords = it
                },
                label = { Text("關鍵字(每行一條:原詞=正詞)") },
                modifier = Modifier.fillMaxWidth(),
            )
        }

        item { HorizontalDivider() }

        item { Text("最近記錄", style = MaterialTheme.typography.titleMedium) }
        items(DesktopServices.history.records.take(20)) { rec ->
            Text(rec.text, style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun SettingSwitch(label: String, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    var state by remember { mutableStateOf(checked) }
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
    ) {
        Text(label, modifier = Modifier.align(androidx.compose.ui.Alignment.CenterVertically))
        Switch(
            checked = state,
            enabled = enabled,
            onCheckedChange = {
                state = it
                onChange(it)
            },
        )
    }
}
