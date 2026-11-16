package com.aurink.app

import android.Manifest
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import com.aurink.core.store.ModelCatalog
import com.aurink.core.store.ModelSpec
import com.aurink.core.store.ModelStatus
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * Setup + management screen: model downloads, the master switches, the
 * keyword list, and recent history. Dictation itself happens in the IME.
 */
class MainActivity : ComponentActivity() {

    private val statusMap = mutableStateMapOf<String, ModelStatus>()
    private var keywordsText by mutableStateOf("")

    private val micPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        micPermission.launch(Manifest.permission.RECORD_AUDIO)
        AurinkServices.refreshModelState()
        keywordsText = AurinkServices.settings.keywords
        refreshStatuses()
        // Model status polling while the screen is up (downloads report through ModelManager).
        lifecycleScope.launch {
            while (true) {
                refreshStatuses()
                delay(500)
            }
        }
        setContent {
            MaterialTheme {
                MainScreen()
            }
        }
    }

    private fun refreshStatuses() {
        for (spec in ModelCatalog.all) {
            statusMap[spec.id] = AurinkServices.models.status(of = spec)
        }
        AurinkServices.asrReady.value = AurinkServices.models.asrReady
    }

    private fun download(spec: ModelSpec) {
        lifecycleScope.launch(Dispatchers.IO) {
            AurinkServices.models.download(spec)
        }
    }

    @Composable
    private fun MainScreen() {
        LazyColumn(
            modifier = Modifier.fillMaxSize().padding(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            item {
                Text("Aurink", style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.Bold)
                Text("離線語音輸入。模型只下載一次,之後完全不連網。")
            }

            item { Text("模型", style = MaterialTheme.typography.titleMedium) }
            items(ModelCatalog.all.filter { it.role != ModelSpec.Role.Diarization }) { spec ->
                ModelRow(spec)
            }

            item {
                HorizontalDivider()
                Text("設定", style = MaterialTheme.typography.titleMedium)
            }
            item {
                SettingSwitch("關鍵詞拼音修正", AurinkServices.settings.keywordCorrection) {
                    AurinkServices.settings.keywordCorrection = it
                }
                SettingSwitch("自動套用拼音修正(不加確認)", AurinkServices.settings.keywordAutoPhonetic) {
                    AurinkServices.settings.keywordAutoPhonetic = it
                }
                SettingSwitch("關鍵詞提示給潤飾模型", AurinkServices.settings.keywordInjection) {
                    AurinkServices.settings.keywordInjection = it
                }
                SettingSwitch("用本機模型潤飾(關閉則只用規則)", AurinkServices.settings.polishWithModel) {
                    AurinkServices.settings.polishWithModel = it
                }
            }

            item {
                Text("關鍵詞(每行一個)", style = MaterialTheme.typography.titleMedium)
                OutlinedTextField(
                    value = keywordsText,
                    onValueChange = {
                        keywordsText = it
                        AurinkServices.settings.keywords = it
                    },
                    modifier = Modifier.fillMaxWidth(),
                    minLines = 3,
                )
            }

            item {
                HorizontalDivider()
                Text("最近記錄", style = MaterialTheme.typography.titleMedium)
            }
            items(AurinkServices.history.records.take(20)) { rec ->
                Text(rec.text, style = MaterialTheme.typography.bodyMedium)
            }

            item {
                Text(
                    "啟用鍵盤:系統設定 → 輸入法 → 管理鍵盤 → 開啟「Aurink 語音輸入」。",
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
    }

    @Composable
    private fun ModelRow(spec: ModelSpec) {
        val status = statusMap[spec.id] ?: ModelStatus.NotDownloaded
        Column {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(spec.title, fontWeight = FontWeight.Medium)
                    Text(spec.summary, style = MaterialTheme.typography.bodySmall)
                }
                when (status) {
                    ModelStatus.Ready -> Text("✓ 已就緒")
                    is ModelStatus.Failed -> Button(onClick = { download(spec) }) { Text("重試") }
                    is ModelStatus.Downloading, ModelStatus.Verifying -> { }
                    ModelStatus.NotDownloaded -> Button(onClick = { download(spec) }) { Text("下載") }
                }
            }
            if (status is ModelStatus.Downloading) {
                LinearProgressIndicator(
                    progress = { status.progress.toFloat() },
                    modifier = Modifier.fillMaxWidth(),
                )
            } else if (status is ModelStatus.Verifying) {
                LinearProgressIndicator(modifier = Modifier.fillMaxWidth())
            }
            if (status is ModelStatus.Failed) {
                Text(status.message, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
            }
        }
    }

    @Composable
    private fun SettingSwitch(label: String, checked: Boolean, onChange: (Boolean) -> Unit) {
        var state by mutableStateOf(checked)
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(label)
            Switch(checked = state, onCheckedChange = {
                state = it
                onChange(it)
            })
        }
    }
}
