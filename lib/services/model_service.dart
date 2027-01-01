import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:runanywhere/runanywhere.dart';

import 'model_org.dart';

/// Service for managing AI models
class ModelService extends ChangeNotifier {
  /// Hydrate the resident-model mirror from the SDK straight away, so the
  /// widget tree reflects anything the native engine already has loaded
  /// (e.g. after a Dart hot restart) instead of reporting "not loaded" until
  /// the first app-driven load or unload.
  ModelService() {
    unawaited(refreshLoadedModels());
  }

  // Model IDs - curated one-per-modality set mirroring the monorepo reference
  // example (examples/flutter/RunAnywhereAI ModelCatalogBootstrap). Each id /
  // url / framework / category matches what the reference registers. Vision
  // carries a second, larger row (families ordered small -> large, as in the
  // reference) so the Vision view can be pointed at a higher-quality VLM.
  static const String llmModelId = 'qwen3.5-0.8b-q4_k_m';
  static const String vlmModelId = 'lfm2.5-vl-450m-q4_k_m';
  static const String vlmLfm25ModelId = 'lfm2.5-vl-3b-q4_k_m';
  static const String sttModelId = 'sherpa-onnx-whisper-tiny.en';
  static const String ttsModelId = 'vits-piper-en_US-lessac-medium';
  static const String vadModelId = 'silero-vad';
  static const String embeddingModelId = 'all-minilm-l6-v2';

  // Display names, kept beside the ids they belong to so a caller can name the
  // model without reaching into the registration block below.
  static const String llmModelName = 'Qwen3.5 0.8B Q4_K_M';
  static const String vlmModelName = 'LFM2.5-VL 450M Q4_K_M';
  static const String vlmLfm25ModelName = 'LFM2.5-VL 3B';
  static const String sttModelName = 'Sherpa Whisper Tiny (ONNX)';
  static const String ttsModelName = 'Piper TTS (US English - Medium)';
  static const String vadModelName = 'Silero VAD';
  static const String embeddingModelName = 'All MiniLM L6 v2 (Embedding)';

  /// "Qwen3.5 0.8B Q4_K_M · Alibaba", for the loader screens. A starter that
  /// only says "the language model" leaves the reader with no idea what is
  /// about to be downloaded or who published it.
  static String get llmCredit => modelCredit(id: llmModelId, name: llmModelName);
  static String get vlmCredit => modelCredit(id: vlmModelId, name: vlmModelName);
  static String get vlmLfm25Credit =>
      modelCredit(id: vlmLfm25ModelId, name: vlmLfm25ModelName);
  static String get sttCredit => modelCredit(id: sttModelId, name: sttModelName);
  static String get ttsCredit => modelCredit(id: ttsModelId, name: ttsModelName);
  static String get vadCredit => modelCredit(id: vadModelId, name: vadModelName);
  static String get embeddingCredit =>
      modelCredit(id: embeddingModelId, name: embeddingModelName);

  // Download state
  bool _isLLMDownloading = false;
  bool _isVLMDownloading = false;
  bool _isSTTDownloading = false;
  bool _isTTSDownloading = false;
  bool _isVADDownloading = false;
  bool _isEmbeddingDownloading = false;

  double _llmDownloadProgress = 0.0;
  double _vlmDownloadProgress = 0.0;
  double _sttDownloadProgress = 0.0;
  double _ttsDownloadProgress = 0.0;
  double _vadDownloadProgress = 0.0;
  double _embeddingDownloadProgress = 0.0;

  // Load state
  bool _isLLMLoading = false;
  bool _isVLMLoading = false;
  bool _isSTTLoading = false;
  bool _isTTSLoading = false;
  bool _isVADLoading = false;

  // Resident-model state. `RunAnywhere.models.state()` is the SDK's async
  // source of truth; widget `build()` needs a synchronous answer, so the
  // categories it reports are mirrored here and refreshed after every
  // load/unload.
  final Set<ModelCategory> _loadedCategories = <ModelCategory>{};

  // Getters
  bool get isLLMDownloading => _isLLMDownloading;
  bool get isVLMDownloading => _isVLMDownloading;
  bool get isSTTDownloading => _isSTTDownloading;
  bool get isTTSDownloading => _isTTSDownloading;
  bool get isVADDownloading => _isVADDownloading;
  bool get isEmbeddingDownloading => _isEmbeddingDownloading;

  double get llmDownloadProgress => _llmDownloadProgress;
  double get vlmDownloadProgress => _vlmDownloadProgress;
  double get sttDownloadProgress => _sttDownloadProgress;
  double get ttsDownloadProgress => _ttsDownloadProgress;
  double get vadDownloadProgress => _vadDownloadProgress;
  double get embeddingDownloadProgress => _embeddingDownloadProgress;

  bool get isLLMLoading => _isLLMLoading;
  bool get isVLMLoading => _isVLMLoading;
  bool get isSTTLoading => _isSTTLoading;
  bool get isTTSLoading => _isTTSLoading;
  bool get isVADLoading => _isVADLoading;

  bool get isLLMLoaded =>
      _loadedCategories.contains(ModelCategory.MODEL_CATEGORY_LANGUAGE);
  bool get isVLMLoaded =>
      _loadedCategories.contains(ModelCategory.MODEL_CATEGORY_MULTIMODAL);
  bool get isSTTLoaded => _loadedCategories
      .contains(ModelCategory.MODEL_CATEGORY_SPEECH_RECOGNITION);
  bool get isTTSLoaded =>
      _loadedCategories.contains(ModelCategory.MODEL_CATEGORY_SPEECH_SYNTHESIS);
  bool get isVADLoaded => _loadedCategories
      .contains(ModelCategory.MODEL_CATEGORY_VOICE_ACTIVITY_DETECTION);

  /// A voice session needs STT + LLM + TTS resident before it can be composed.
  bool get isVoiceAgentReady => isSTTLoaded && isLLMLoaded && isTTSLoaded;

  /// Pull the resident-model set from the SDK into the synchronous mirror the
  /// widget tree reads.
  Future<void> refreshLoadedModels() async {
    try {
      final state = await RunAnywhere.models.state();
      _loadedCategories
        ..clear()
        ..addAll(state.loaded.keys);
    } catch (e) {
      debugPrint('Failed to read model state: $e');
    }
    notifyListeners();
  }

  /// Register default models with the SDK — one small, curated model per
  /// exposed modality. Ids / urls / framework / category are copied verbatim
  /// from the monorepo reference example so the two stay in lockstep. Safe to
  /// re-run: commons merges runtime fields on re-registration.
  static Future<void> registerDefaultModels() async {
    // LLM Model - Qwen3.5 0.8B, the smallest current-generation chat model.
    try {
      await RunAnywhere.models.register(
        ModelRegistration.url(
          id: llmModelId,
          name: 'Qwen3.5 0.8B Q4_K_M',
          url:
              'https://huggingface.co/unsloth/Qwen3.5-0.8B-GGUF/resolve/main/Qwen3.5-0.8B-Q4_K_M.gguf',
          framework: InferenceFramework.INFERENCE_FRAMEWORK_LLAMA_CPP,
          category: ModelCategory.MODEL_CATEGORY_LANGUAGE,
          memoryRequirementBytes: 900000000, // 532,517,120 B of weights plus KV cache
        ),
      );
    } catch (e) {
      debugPrint('Failed to register LLM model: $e');
    }

    // VLM Model - LFM2.5-VL 450M (LiquidAI), multi-file: Q4_K_M weights plus
    // the matching mmproj vision projector. BOTH files are required: without
    // the mmproj the model still loads, as text-only, and silently ignores
    // every image. Both land in the same folder so llama.cpp finds the
    // projector next to the weights. Per-file roles are left unset:
    // `models.register` fills them in through the commons classifier, which is
    // what tags `mmproj-*` as the vision projector.
    try {
      await RunAnywhere.models.register(
        ModelRegistration.multiFile(
          id: vlmModelId,
          name: vlmModelName,
          files: [
            ModelFileDescriptor(
              filename: 'LFM2.5-VL-450M-Q4_K_M.gguf',
              url:
                  'https://huggingface.co/LiquidAI/LFM2.5-VL-450M-GGUF/resolve/1abed04b6fe71314d8c446a1371c03d7c332266d/LFM2.5-VL-450M-Q4_K_M.gguf',
            ),
            ModelFileDescriptor(
              filename: 'mmproj-LFM2.5-VL-450m-BF16.gguf',
              url:
                  'https://huggingface.co/LiquidAI/LFM2.5-VL-450M-GGUF/resolve/1abed04b6fe71314d8c446a1371c03d7c332266d/mmproj-LFM2.5-VL-450m-BF16.gguf',
            ),
          ],
          framework: InferenceFramework.INFERENCE_FRAMEWORK_LLAMA_CPP,
          category: ModelCategory.MODEL_CATEGORY_MULTIMODAL,
          memoryRequirementBytes: 700000000,
        ),
      );
    } catch (e) {
      debugPrint('Failed to register VLM model: $e');
    }

    // VLM Model - LFM2.5-VL 3B (LiquidAI), the same pairing of weights and
    // projector. Much heavier than the 450M row, so it is registered alongside
    // it instead of replacing the Vision view's default.
    try {
      const files = [
        (
          url:
              'https://huggingface.co/LiquidAI/LFM2.5-VL-3B-GGUF/resolve/main/LFM2.5-VL-3B-Q4_K_M.gguf',
          filename: 'LFM2.5-VL-3B-Q4_K_M.gguf',
        ),
        (
          url:
              'https://huggingface.co/LiquidAI/LFM2.5-VL-3B-GGUF/resolve/main/mmproj-LFM2.5-VL-3B-Q8_0.gguf',
          filename: 'mmproj-LFM2.5-VL-3B-Q8_0.gguf',
        ),
      ];
      final descriptors = files
          .map(
            (file) => ModelFileDescriptor(
              filename: file.filename,
              url: file.url,
            ),
          )
          .toList();
      await RunAnywhere.models.register(
        ModelRegistration.multiFile(
          id: vlmLfm25ModelId,
          name: 'LFM2.5-VL 3B',
          files: descriptors,
          framework: InferenceFramework.INFERENCE_FRAMEWORK_LLAMA_CPP,
          category: ModelCategory.MODEL_CATEGORY_MULTIMODAL,
          // Sum of the two file sizes on HuggingFace: Q4_K_M weights
          // (1,674,454,240 B) + Q8_0 mmproj (583,109,120 B).
          memoryRequirementBytes: 2257563360,
        ),
      );
    } catch (e) {
      debugPrint('Failed to register LFM2.5-VL model: $e');
    }

    // STT Model - Whisper Tiny English (fast transcription)
    // Using tar.gz format from RunanywhereAI for fast native extraction
    try {
      await RunAnywhere.models.register(
        ModelRegistration.archive(
          id: sttModelId,
          name: 'Sherpa Whisper Tiny (ONNX)',
          url:
              'https://github.com/RunanywhereAI/sherpa-onnx/releases/download/runanywhere-models-v1/sherpa-onnx-whisper-tiny.en.tar.gz',
          archiveType: ArchiveType.ARCHIVE_TYPE_TAR_GZ,
          structure: ArchiveStructure.ARCHIVE_STRUCTURE_NESTED_DIRECTORY,
          framework: InferenceFramework.INFERENCE_FRAMEWORK_SHERPA,
          category: ModelCategory.MODEL_CATEGORY_SPEECH_RECOGNITION,
          memoryRequirementBytes: 75000000,
        ),
      );
    } catch (e) {
      debugPrint('Failed to register STT model: $e');
    }

    // TTS Model - Piper TTS (US English - Medium quality)
    // Using officially supported Piper model for reliable TTS
    try {
      await RunAnywhere.models.register(
        ModelRegistration.archive(
          id: ttsModelId,
          name: 'Piper TTS (US English - Medium)',
          url:
              'https://github.com/RunanywhereAI/sherpa-onnx/releases/download/runanywhere-models-v1/vits-piper-en_US-lessac-medium.tar.gz',
          archiveType: ArchiveType.ARCHIVE_TYPE_TAR_GZ,
          structure: ArchiveStructure.ARCHIVE_STRUCTURE_NESTED_DIRECTORY,
          framework: InferenceFramework.INFERENCE_FRAMEWORK_SHERPA,
          category: ModelCategory.MODEL_CATEGORY_SPEECH_SYNTHESIS,
          memoryRequirementBytes: 65000000,
        ),
      );
    } catch (e) {
      debugPrint('Failed to register TTS model: $e');
    }

    // VAD Model - Silero VAD (single-file ONNX)
    try {
      await RunAnywhere.models.register(
        ModelRegistration.url(
          id: vadModelId,
          name: 'Silero VAD',
          url:
              'https://github.com/snakers4/silero-vad/raw/master/src/silero_vad/data/silero_vad.onnx',
          framework: InferenceFramework.INFERENCE_FRAMEWORK_ONNX,
          category: ModelCategory.MODEL_CATEGORY_VOICE_ACTIVITY_DETECTION,
          memoryRequirementBytes: 2327524,
        ),
      );
    } catch (e) {
      debugPrint('Failed to register VAD model: $e');
    }

    // Embedding Model - All MiniLM L6 v2 (multi-file: model.onnx + vocab.txt).
    // Powers the RAG pipeline. Both files must land in the same folder so the
    // C++ RAG pipeline finds the vocab next to the model. Per-file roles are
    // left unset: `models.register` fills them in through the commons
    // classifier, so the app never restates the SDK's filename conventions.
    try {
      const files = [
        (
          url:
              'https://huggingface.co/Xenova/all-MiniLM-L6-v2/resolve/main/onnx/model.onnx',
          filename: 'model.onnx',
        ),
        (
          url:
              'https://huggingface.co/Xenova/all-MiniLM-L6-v2/resolve/main/vocab.txt',
          filename: 'vocab.txt',
        ),
      ];
      final descriptors = files
          .map(
            (file) => ModelFileDescriptor(
              filename: file.filename,
              url: file.url,
            ),
          )
          .toList();
      await RunAnywhere.models.register(
        ModelRegistration.multiFile(
          id: embeddingModelId,
          name: 'All MiniLM L6 v2 (Embedding)',
          files: descriptors,
          framework: InferenceFramework.INFERENCE_FRAMEWORK_ONNX,
          category: ModelCategory.MODEL_CATEGORY_EMBEDDING,
          memoryRequirementBytes: 25500000,
        ),
      );
    } catch (e) {
      debugPrint('Failed to register embedding model: $e');
    }
  }

  /// Look up the fully-populated proto [ModelInfo] for a registered id.
  Future<ModelInfo?> modelInfo(String modelId) => RunAnywhere.models.get(modelId);

  /// Check if a model is downloaded
  Future<bool> isModelDownloaded(String modelId) async {
    final model = await RunAnywhere.models.get(modelId);
    return model != null && model.localPath.isNotEmpty;
  }

  /// Drive one `models.download` stream, reporting commons-owned progress.
  ///
  /// Throws the SDK's own [SDKException] on a terminal failure so callers see
  /// the real reason rather than a silently-empty download.
  Future<void> _download(
    String modelId,
    void Function(double progress) onProgress,
  ) async {
    await for (final event in RunAnywhere.models.download(modelId)) {
      switch (event) {
        case DownloadProgressEvent(
            :final overallProgress,
            :final bytesDone,
            :final bytesTotal,
          ):
          onProgress(
            overallProgress ??
                (bytesTotal > 0 ? bytesDone / bytesTotal : 0.0),
          );
        case DownloadCompleted():
          onProgress(1.0);
        case DownloadFailed(:final error):
          throw error;
        case DownloadCancelled():
          return;
        // Lifecycle markers with nothing to render: the progress readout is
        // driven solely by DownloadProgressEvent. Spelled out rather than
        // folded into a `default` so the analyzer flags a new DownloadEvent
        // variant here instead of silently swallowing it.
        case DownloadStarted():
        case DownloadVerifying():
        case DownloadExtracting():
          break;
      }
    }
  }

  /// Download and load LLM model
  Future<void> downloadAndLoadLLM() async {
    if (_isLLMDownloading || _isLLMLoading) return;

    final isDownloaded = await isModelDownloaded(llmModelId);

    if (!isDownloaded) {
      _isLLMDownloading = true;
      _llmDownloadProgress = 0.0;
      notifyListeners();

      try {
        await _download(llmModelId, (progress) {
          _llmDownloadProgress = progress;
          notifyListeners();
        });
      } catch (e) {
        debugPrint('LLM download error: $e');
      }

      _isLLMDownloading = false;
      notifyListeners();
    }

    // Load the model
    _isLLMLoading = true;
    notifyListeners();

    try {
      await RunAnywhere.models.load(llmModelId);
    } catch (e) {
      debugPrint('LLM load error: $e');
    }

    _isLLMLoading = false;
    await refreshLoadedModels();
  }

  /// Download and load a VLM model.
  ///
  /// Defaults to the Vision view's model ([vlmModelId]); pass
  /// [vlmLfm25ModelId] to drive the larger LFM2.5-VL 3B row through the same
  /// vision slot.
  Future<void> downloadAndLoadVLM({String modelId = vlmModelId}) async {
    if (_isVLMDownloading || _isVLMLoading) return;

    final isDownloaded = await isModelDownloaded(modelId);

    if (!isDownloaded) {
      _isVLMDownloading = true;
      _vlmDownloadProgress = 0.0;
      notifyListeners();

      try {
        await _download(modelId, (progress) {
          _vlmDownloadProgress = progress;
          notifyListeners();
        });
      } catch (e) {
        debugPrint('VLM download error: $e');
      }

      _isVLMDownloading = false;
      notifyListeners();
    }

    // Load the model
    _isVLMLoading = true;
    notifyListeners();

    try {
      await RunAnywhere.models.load(modelId);
    } catch (e) {
      debugPrint('VLM load error: $e');
    }

    _isVLMLoading = false;
    await refreshLoadedModels();
  }

  /// Download and load STT model
  Future<void> downloadAndLoadSTT() async {
    if (_isSTTDownloading || _isSTTLoading) return;

    final isDownloaded = await isModelDownloaded(sttModelId);

    if (!isDownloaded) {
      _isSTTDownloading = true;
      _sttDownloadProgress = 0.0;
      notifyListeners();

      try {
        await _download(sttModelId, (progress) {
          _sttDownloadProgress = progress;
          notifyListeners();
        });
      } catch (e) {
        debugPrint('STT download error: $e');
      }

      _isSTTDownloading = false;
      notifyListeners();
    }

    // Load the model
    _isSTTLoading = true;
    notifyListeners();

    try {
      await RunAnywhere.models.load(sttModelId);
    } catch (e) {
      debugPrint('STT load error: $e');
    }

    _isSTTLoading = false;
    await refreshLoadedModels();
  }

  /// Download and load TTS model
  Future<void> downloadAndLoadTTS() async {
    if (_isTTSDownloading || _isTTSLoading) return;

    final isDownloaded = await isModelDownloaded(ttsModelId);

    if (!isDownloaded) {
      _isTTSDownloading = true;
      _ttsDownloadProgress = 0.0;
      notifyListeners();

      try {
        await _download(ttsModelId, (progress) {
          _ttsDownloadProgress = progress;
          notifyListeners();
        });
      } catch (e) {
        debugPrint('TTS download error: $e');
      }

      _isTTSDownloading = false;
      notifyListeners();
    }

    // Load the model
    _isTTSLoading = true;
    notifyListeners();

    try {
      await RunAnywhere.models.load(ttsModelId);
    } catch (e) {
      debugPrint('TTS load error: $e');
    }

    _isTTSLoading = false;
    await refreshLoadedModels();
  }

  /// Download and load VAD model
  Future<void> downloadAndLoadVAD() async {
    if (_isVADDownloading || _isVADLoading) return;

    final isDownloaded = await isModelDownloaded(vadModelId);

    if (!isDownloaded) {
      _isVADDownloading = true;
      _vadDownloadProgress = 0.0;
      notifyListeners();

      try {
        await _download(vadModelId, (progress) {
          _vadDownloadProgress = progress;
          notifyListeners();
        });
      } catch (e) {
        debugPrint('VAD download error: $e');
      }

      _isVADDownloading = false;
      notifyListeners();
    }

    // Load the model
    _isVADLoading = true;
    notifyListeners();

    try {
      await RunAnywhere.models.load(vadModelId);
    } catch (e) {
      debugPrint('VAD load error: $e');
    }

    _isVADLoading = false;
    await refreshLoadedModels();
  }

  /// Ensure the RAG prerequisites (embedding + LLM) are downloaded.
  ///
  /// `RunAnywhere.rag.open` loads both models by id when the session is
  /// created, so they only need to be present on disk here — the Knowledge
  /// view then opens the session with a [ModelRef] per model.
  Future<void> downloadRAGDependencies() async {
    if (_isEmbeddingDownloading) return;

    _isEmbeddingDownloading = true;
    _embeddingDownloadProgress = 0.0;
    notifyListeners();

    try {
      if (!await isModelDownloaded(embeddingModelId)) {
        await _download(embeddingModelId, (progress) {
          _embeddingDownloadProgress = progress;
          notifyListeners();
        });
      }
      if (!await isModelDownloaded(llmModelId)) {
        _isLLMDownloading = true;
        notifyListeners();
        await _download(llmModelId, (progress) {
          _llmDownloadProgress = progress;
          notifyListeners();
        });
        _isLLMDownloading = false;
      }
    } catch (e) {
      debugPrint('RAG dependency download error: $e');
    }

    _isEmbeddingDownloading = false;
    notifyListeners();
  }

  /// True once both RAG dependencies (embedding + LLM) are on disk.
  Future<bool> isRAGReady() async {
    return await isModelDownloaded(embeddingModelId) &&
        await isModelDownloaded(llmModelId);
  }

  /// Download and load all models for voice agent
  Future<void> downloadAndLoadAllModels() async {
    await Future.wait([
      downloadAndLoadLLM(),
      downloadAndLoadSTT(),
      downloadAndLoadTTS(),
    ]);
  }

  /// Unload all models
  Future<void> unloadAllModels() async {
    await RunAnywhere.models.unloadAll();
    await refreshLoadedModels();
  }
}
