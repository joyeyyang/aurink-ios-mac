package com.aurink.core.store

import com.aurink.core.util.PlatformFiles

/**
 * Download/install bookkeeping for model files. Loading models into memory
 * belongs to the ASR/polish engines (Phase 2).
 *
 * Ported from Shared/Store/ModelManager.swift. The actual HTTP download is
 * platform code: supply a [ModelDownloader] (Phase 2; Android: an OkHttp or
 * DownloadManager implementation, desktop: java.net.http). Everything else -
 * status tracking, size check, sha256 verify, atomic install - is here and
 * covered by the ported StoreSelfTest.
 */
class ModelManager(
    private val rootProvider: () -> String = { AppPaths.modelsDir },
    private val asrModelKindRaw: () -> String? = { null },
    private val downloader: ModelDownloader? = null,
) {

    /** Platform download hook. Phase 2 supplies the real one per platform. */
    interface ModelDownloader {
        fun download(
            spec: ModelSpec,
            onProgress: (Double) -> Unit,
            onFinish: (tmpPath: String?, error: String?) -> Unit,
        )
        fun cancel(spec: ModelSpec)
    }

    private val _status = HashMap<String, ModelStatus>()
    val status: Map<String, ModelStatus> get() = _status

    init {
        refresh()
    }

    fun filePath(spec: ModelSpec): String = "${rootProvider()}/${spec.file}"

    fun status(of: ModelSpec): ModelStatus = _status[of.id] ?: ModelStatus.NotDownloaded

    /** Re-reads the disk. A file counts as ready when its size matches the manifest. */
    fun refresh() {
        for (spec in ModelCatalog.all) {
            when (_status[spec.id]) {
                is ModelStatus.Downloading, is ModelStatus.Verifying -> continue
                else -> Unit
            }
            val size = PlatformFiles.fileSize(filePath(spec))
            _status[spec.id] = if (size == spec.bytes) ModelStatus.Ready else ModelStatus.NotDownloaded
        }
    }

    fun isReady(id: String): Boolean {
        val s = ModelCatalog.spec(id) ?: return false
        return status(of = s) == ModelStatus.Ready
    }

    /** Speech model (weights + tokens) present. */
    val asrReady: Boolean
        get() = ModelCatalog.activeASR(asrModelKindRaw()).all { status(of = it) == ModelStatus.Ready }

    /** Local path of the selected polish model, null when not downloaded. */
    fun llmPath(selectedID: String): String? {
        val s = ModelCatalog.spec(selectedID)
        if (s == null || s.role != ModelSpec.Role.Llm || status(of = s) != ModelStatus.Ready) return null
        return filePath(s)
    }

    /** Local paths of the diarization models, null until both are downloaded. */
    val diarizationFiles: Pair<String, String>?
        get() {
            val seg = ModelCatalog.spec("diar-segmentation-pyannote3")
            val emb = ModelCatalog.spec("diar-embedding-campplus")
            if (seg == null || emb == null) return null
            if (status(of = seg) != ModelStatus.Ready || status(of = emb) != ModelStatus.Ready) return null
            return filePath(seg) to filePath(emb)
        }

    /** Folder holding the ASR model and its tokens file (the ASR engine loads from here). */
    val asrDirectory: String
        get() {
            val rel = ModelCatalog.activeASR(asrModelKindRaw()).firstOrNull()?.file ?: "asr/model.int8.onnx"
            return "${rootProvider()}/${rel.substringBeforeLast('/')}"
        }

    fun download(spec: ModelSpec) {
        when (status(of = spec)) {
            is ModelStatus.Downloading, is ModelStatus.Verifying, ModelStatus.Ready -> return
            else -> Unit
        }
        val dl = downloader ?: run {
            _status[spec.id] = ModelStatus.Failed("尚未接上平台下載器 (Phase 2)")
            return
        }
        _status[spec.id] = ModelStatus.Downloading(0.0)
        dl.download(
            spec,
            onProgress = { p ->
                if (_status[spec.id] is ModelStatus.Downloading) _status[spec.id] = ModelStatus.Downloading(p)
            },
            onFinish = { tmp, err ->
                if (_status[spec.id] !is ModelStatus.Downloading) {
                    if (tmp != null) PlatformFiles.delete(tmp)
                    return@download
                }
                if (err != null) {
                    _status[spec.id] = ModelStatus.Failed(err)
                    return@download
                }
                if (tmp == null) {
                    _status[spec.id] = ModelStatus.Failed("下載失敗")
                    return@download
                }
                _status[spec.id] = ModelStatus.Verifying
                val result = verifyAndInstall(tmp = tmp, dest = filePath(spec), bytes = spec.bytes, sha256 = spec.sha256)
                _status[spec.id] = result ?: ModelStatus.Ready
            },
        )
    }

    /** Downloads everything the app needs (speech + the selected polish model). */
    fun downloadRequired(llmID: String) {
        val active = ModelCatalog.activeASR(asrModelKindRaw())
        for (s in ModelCatalog.all) {
            if (active.any { it.id == s.id } || s.id == llmID) download(s)
        }
    }

    fun cancel(spec: ModelSpec) {
        downloader?.cancel(spec)
        _status[spec.id] = ModelStatus.NotDownloaded
    }

    fun delete(spec: ModelSpec) {
        cancel(spec)
        PlatformFiles.delete(filePath(spec))
        _status[spec.id] = ModelStatus.NotDownloaded
    }

    companion object {
        /** Returns null on success, or the failure status. */
        fun verifyAndInstall(tmp: String, dest: String, bytes: Long, sha256: String): ModelStatus.Failed? {
            try {
                val size = PlatformFiles.fileSize(tmp)
                if (size != bytes) {
                    PlatformFiles.delete(tmp)
                    return ModelStatus.Failed("檔案大小不符")
                }
                val hash = PlatformFiles.sha256Hex(tmp)
                if (hash != sha256) {
                    PlatformFiles.delete(tmp)
                    return ModelStatus.Failed("檢查碼不符,請重新下載")
                }
                val parent = dest.substringBeforeLast('/', "")
                if (parent.isNotEmpty()) PlatformFiles.mkdirs(parent)
                if (PlatformFiles.exists(dest)) PlatformFiles.delete(dest)
                PlatformFiles.move(tmp, dest)
                return null
            } catch (e: Exception) {
                PlatformFiles.delete(tmp)
                return ModelStatus.Failed(e.message ?: "install failed")
            }
        }
    }
}
