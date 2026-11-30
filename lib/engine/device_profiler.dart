import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/services.dart';

/// Snapshot of real-device hardware, OS, memory, and CPU telemetry.
///
/// Unsupported measurements are explicitly `null` rather than `0` so they are
/// never confused with zero-valued measurements.
class DeviceProfileInfo {
  const DeviceProfileInfo({
    required this.platform,
    required this.deviceModel,
    required this.osVersion,
    required this.appVersion,
    required this.processRssBytes,
    this.totalRamBytes,
    this.availableRamBytes,
    this.nativeHeapBytes,
    this.cpuTimeMs,
    this.isEmulator,
  });

  final String platform;
  final String deviceModel;
  final String osVersion;
  final String appVersion;
  final int processRssBytes;
  final int? totalRamBytes;
  final int? availableRamBytes;
  final int? nativeHeapBytes;
  final int? cpuTimeMs;
  final bool? isEmulator;

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'deviceModel': deviceModel,
        'osVersion': osVersion,
        'appVersion': appVersion,
        'processRssBytes': processRssBytes,
        'totalRamBytes': totalRamBytes,
        'availableRamBytes': availableRamBytes,
        'nativeHeapBytes': nativeHeapBytes,
        'cpuTimeMs': cpuTimeMs,
        'isEmulator': isEmulator,
      };
}

/// Per-utterance timing and buffer health metrics for the live pipeline.
class PipelineTimingSample {
  const PipelineTimingSample({
    required this.vadDurationMs,
    required this.whisperDurationMs,
    required this.matchingDurationMs,
    required this.totalPipelineDurationMs,
    this.droppedFrames = 0,
    this.bufferOverflows = 0,
  });

  final double vadDurationMs;
  final double whisperDurationMs;
  final double matchingDurationMs;
  final double totalPipelineDurationMs;
  final int droppedFrames;
  final int bufferOverflows;
}

/// Aggregated profiling report for a real-device or local evaluation session.
class DeviceProfilingReport {
  const DeviceProfilingReport({
    required this.deviceInfo,
    required this.modelInitTimeMs,
    required this.firstAsrResultLatencyMs,
    required this.firstStableWordLatencyMs,
    required this.finalUtteranceLatencyMs,
    required this.sampleCount,
    required this.meanPipelineLatencyMs,
    required this.p50PipelineLatencyMs,
    required this.p95PipelineLatencyMs,
    required this.meanVadDurationMs,
    required this.meanWhisperDurationMs,
    required this.meanMatchingDurationMs,
    required this.peakRssBytes,
    required this.averageRssBytes,
    required this.totalDroppedFrames,
    required this.totalBufferOverflows,
    this.cpuTimeDeltaMs,
  });

  final DeviceProfileInfo deviceInfo;
  final double modelInitTimeMs;
  final double? firstAsrResultLatencyMs;
  final double? firstStableWordLatencyMs;
  final double? finalUtteranceLatencyMs;
  final int sampleCount;
  final double meanPipelineLatencyMs;
  final double p50PipelineLatencyMs;
  final double p95PipelineLatencyMs;
  final double meanVadDurationMs;
  final double meanWhisperDurationMs;
  final double meanMatchingDurationMs;
  final int peakRssBytes;
  final int averageRssBytes;
  final int totalDroppedFrames;
  final int totalBufferOverflows;
  final int? cpuTimeDeltaMs;

  Map<String, dynamic> toJson() => {
        'deviceInfo': deviceInfo.toJson(),
        'modelInitTimeMs': modelInitTimeMs,
        'firstAsrResultLatencyMs': firstAsrResultLatencyMs,
        'firstStableWordLatencyMs': firstStableWordLatencyMs,
        'finalUtteranceLatencyMs': finalUtteranceLatencyMs,
        'sampleCount': sampleCount,
        'meanPipelineLatencyMs': meanPipelineLatencyMs,
        'p50PipelineLatencyMs': p50PipelineLatencyMs,
        'p95PipelineLatencyMs': p95PipelineLatencyMs,
        'meanVadDurationMs': meanVadDurationMs,
        'meanWhisperDurationMs': meanWhisperDurationMs,
        'meanMatchingDurationMs': meanMatchingDurationMs,
        'peakRssBytes': peakRssBytes,
        'averageRssBytes': averageRssBytes,
        'totalDroppedFrames': totalDroppedFrames,
        'totalBufferOverflows': totalBufferOverflows,
        'cpuTimeDeltaMs': cpuTimeDeltaMs,
      };
}

/// Collects real-device hardware/memory/CPU telemetry and per-stage pipeline
/// timings without fabricating unsupported metrics.
class PipelineProfiler {
  PipelineProfiler({this.appVersion = '1.0.0+1'});

  static const MethodChannel _channel = MethodChannel('tilawa/device_profiler');

  final String appVersion;
  final List<PipelineTimingSample> _samples = <PipelineTimingSample>[];
  final List<int> _rssSamples = <int>[];

  double _modelInitTimeMs = 0.0;
  double? _firstAsrResultLatencyMs;
  double? _firstStableWordLatencyMs;
  double? _finalUtteranceLatencyMs;
  int? _startCpuTimeMs;
  int? _endCpuTimeMs;

  void recordModelInit(double initMs) {
    _modelInitTimeMs = initMs;
  }

  void recordFirstAsrResultLatency(double latencyMs) {
    _firstAsrResultLatencyMs ??= latencyMs;
  }

  void recordFirstStableWordLatency(double latencyMs) {
    _firstStableWordLatencyMs ??= latencyMs;
  }

  void recordFinalUtteranceLatency(double latencyMs) {
    _finalUtteranceLatencyMs = latencyMs;
  }

  void recordSample(PipelineTimingSample sample) {
    _samples.add(sample);
    _rssSamples.add(ProcessInfo.currentRss);
  }

  Future<void> markSessionStart() async {
    final info = await collectDeviceInfo(appVersion: appVersion);
    _startCpuTimeMs = info.cpuTimeMs;
    _rssSamples.add(info.processRssBytes);
  }

  Future<DeviceProfilingReport> buildReport() async {
    final info = await collectDeviceInfo(appVersion: appVersion);
    _endCpuTimeMs = info.cpuTimeMs;
    _rssSamples.add(info.processRssBytes);

    final cpuDelta = (_startCpuTimeMs != null && _endCpuTimeMs != null)
        ? math.max(0, _endCpuTimeMs! - _startCpuTimeMs!)
        : null;

    final peakRss = _rssSamples.isEmpty
        ? info.processRssBytes
        : _rssSamples.reduce(math.max);
    final avgRss = _rssSamples.isEmpty
        ? info.processRssBytes
        : (_rssSamples.reduce((a, b) => a + b) / _rssSamples.length).round();

    if (_samples.isEmpty) {
      return DeviceProfilingReport(
        deviceInfo: info,
        modelInitTimeMs: _modelInitTimeMs,
        firstAsrResultLatencyMs: _firstAsrResultLatencyMs,
        firstStableWordLatencyMs: _firstStableWordLatencyMs,
        finalUtteranceLatencyMs: _finalUtteranceLatencyMs,
        sampleCount: 0,
        meanPipelineLatencyMs: 0.0,
        p50PipelineLatencyMs: 0.0,
        p95PipelineLatencyMs: 0.0,
        meanVadDurationMs: 0.0,
        meanWhisperDurationMs: 0.0,
        meanMatchingDurationMs: 0.0,
        peakRssBytes: peakRss,
        averageRssBytes: avgRss,
        totalDroppedFrames: 0,
        totalBufferOverflows: 0,
        cpuTimeDeltaMs: cpuDelta,
      );
    }

    final totalLatencies =
        _samples.map((s) => s.totalPipelineDurationMs).toList()..sort();
    final n = totalLatencies.length;
    final p50 = totalLatencies[((n - 1) * 0.50).round().clamp(0, n - 1)];
    final p95 = totalLatencies[((n - 1) * 0.95).round().clamp(0, n - 1)];

    return DeviceProfilingReport(
      deviceInfo: info,
      modelInitTimeMs: _modelInitTimeMs,
      firstAsrResultLatencyMs: _firstAsrResultLatencyMs,
      firstStableWordLatencyMs: _firstStableWordLatencyMs,
      finalUtteranceLatencyMs: _finalUtteranceLatencyMs,
      sampleCount: n,
      meanPipelineLatencyMs:
          totalLatencies.reduce((a, b) => a + b) / n,
      p50PipelineLatencyMs: p50,
      p95PipelineLatencyMs: p95,
      meanVadDurationMs:
          _samples.fold<double>(0, (s, e) => s + e.vadDurationMs) / n,
      meanWhisperDurationMs:
          _samples.fold<double>(0, (s, e) => s + e.whisperDurationMs) / n,
      meanMatchingDurationMs:
          _samples.fold<double>(0, (s, e) => s + e.matchingDurationMs) / n,
      peakRssBytes: peakRss,
      averageRssBytes: avgRss,
      totalDroppedFrames:
          _samples.fold<int>(0, (s, e) => s + e.droppedFrames),
      totalBufferOverflows:
          _samples.fold<int>(0, (s, e) => s + e.bufferOverflows),
      cpuTimeDeltaMs: cpuDelta,
    );
  }

  /// Queries native Android telemetry when available, returning `null` for
  /// unsupported metrics in non-Android / headless environments.
  static Future<DeviceProfileInfo> collectDeviceInfo({
    String appVersion = '1.0.0+1',
  }) async {
    final rss = ProcessInfo.currentRss;
    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>('getInfo');
        if (raw != null) {
          return DeviceProfileInfo(
            platform: 'android',
            deviceModel: (raw['deviceModel'] ?? 'unknown').toString(),
            osVersion: (raw['osVersion'] ?? Platform.operatingSystemVersion)
                .toString(),
            appVersion: (raw['appVersion'] ?? appVersion).toString(),
            processRssBytes: rss,
            totalRamBytes: raw['totalRamBytes'] as int?,
            availableRamBytes: raw['availableRamBytes'] as int?,
            nativeHeapBytes: raw['nativeHeapBytes'] as int?,
            cpuTimeMs: raw['cpuTimeMs'] as int?,
            isEmulator: raw['isEmulator'] as bool?,
          );
        }
      } catch (_) {
        // Fallback below if channel is unavailable (e.g., headless test).
      }
    }

    return DeviceProfileInfo(
      platform: Platform.operatingSystem,
      deviceModel: Platform.localHostname,
      osVersion: Platform.operatingSystemVersion,
      appVersion: appVersion,
      processRssBytes: rss,
      totalRamBytes: null,
      availableRamBytes: null,
      nativeHeapBytes: null,
      cpuTimeMs: null,
      isEmulator: null,
    );
  }
}
