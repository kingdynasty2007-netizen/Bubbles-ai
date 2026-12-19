import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:dio/dio.dart' show CancelToken;
import 'package:uuid/uuid.dart';

import '../../../core/models/chat_models.dart';
import '../../../shared/widgets/confirm_action_sheet.dart';
import '../../providers/domain/ai_provider.dart';
import '../domain/agent_event.dart';
import '../domain/agent_tool.dart';
import 'agent_guards.dart';

/// ReAct-style agent loop: think → act → observe → repeat.
///
/// The engine is UI-agnostic: confirmations are requested through the
/// [requestConfirmation] callback and surfaced by the chat layer.
class AgentEngine {
  AgentEngine({
    this.maxSteps = 50,
    this.maxDuration = const Duration(minutes: 3),
  });

  static const _uuid = Uuid();

  /// Safety bound so a runaway model can't loop forever.
  final int maxSteps;

  static const List<Duration> _retryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 12),
  ];

  /// Total time limit for one run.
  final Duration maxDuration;

  Stream<AgentEvent> run({
    required AIProvider provider,
    required List<ChatMessage> history,
    required String model,
    required GenerationParams params,
    required List<AgentTool> tools,
    required ConfirmationPolicy policy,
    required Future<ConfirmResult> Function(
      AgentTool tool,
      ToolCallInfo call,
    ) requestConfirmation,

    /// Tool names the user permanently approved ("Always") this session,
    /// plus per-MCP-tool forced confirmations applied by the caller.
    Set<String> sessionApproved = const {},
    Set<String> forceConfirm = const {},
    CancelToken? cancelToken,
  }) async* {
    final runStopwatch = Stopwatch()..start();
    final messages = List<ChatMessage>.from(history);
    final approved = Set<String>.from(sessionApproved);
    var cancelled = false;
    var completedSteps = 0;
    final guard = LoopGuard(maxDuration: maxDuration);
    String? stopReason;
    String? lastObservation;
    var aborted = false;

    for (var step = 0; step < maxSteps; step++) {
      if (cancelToken?.isCancelled ?? false) {
        cancelled = true;
        break;
      }

      final timeStop = guard.checkTime();
      if (timeStop != null) {
        stopReason = timeStop;
        break;
      }
      AgentGuards.pruneScreenReads(messages);

      completedSteps = step + 1;
      final stepStopwatch = Stopwatch()..start();
      var modelElapsedMs = 0;
      var toolElapsedMs = 0;
      final stepToolNames = <String>[];
      yield AgentStatusEvent(
        step == 0 ? 'Thinking…' : 'Thinking (step ${step + 1})…',
      );

      final textBuffer = StringBuffer();
      final toolCalls = <ToolCallInfo>[];
      String? streamError;

      final modelStopwatch = Stopwatch()..start();
      for (var attempt = 0;; attempt++) {
        streamError = null;
        await for (final event in provider.streamMessage(ChatRequest(
          messages: messages,
          model: model,
          params: params,
          tools: tools.map((t) => t.toSpec()).toList(),
          cancelToken: cancelToken,
        ))) {
          switch (event) {
            case TextDeltaEvent(:final text):
              textBuffer.write(text);
              yield AgentTextDeltaEvent(text);
            case SpeedMetricsEvent():
              break;
            case ToolCallsEvent(:final calls):
              toolCalls.addAll(calls);
            case UsageEvent(:final usage):
              yield AgentUsageEvent(usage);
            case StreamDoneEvent():
              break;
            case StreamErrorEvent(:final message):
              streamError = message;
          }
          if (cancelToken?.isCancelled ?? false) {
            cancelled = true;
            break;
          }
        }
        if (cancelled) break;
        // A busy server (503 and similar) usually clears in seconds. Retry
        // only when nothing has been received yet, so nothing is repeated.
        final retriable = streamError != null &&
            textBuffer.isEmpty &&
            toolCalls.isEmpty &&
            AgentGuards.isTransientError(streamError) &&
            attempt < _retryDelays.length;
        if (!retriable) break;
        yield AgentStatusEvent(
          'The model is busy. Retrying (${attempt + 1} of ${_retryDelays.length})…',
        );
        await Future<void>.delayed(_retryDelays[attempt]);
        if (cancelToken?.isCancelled ?? false) {
          cancelled = true;
          break;
        }
      }

      modelStopwatch.stop();
      modelElapsedMs = modelStopwatch.elapsedMilliseconds;
      if (cancelled) {
        stepStopwatch.stop();
        debugPrint('[agent] step ${step + 1} model=${modelElapsedMs}ms tool=<none> 0ms total=${stepStopwatch.elapsedMilliseconds}ms');
        break;
      }

      if (streamError != null) {
        yield AgentRunErrorEvent(streamError);
        aborted = true;
        if (lastObservation != null) {
          yield AgentTextDeltaEvent(
            '\n\nThe model hit an error before it could answer '
            '(${AgentGuards.shorten(streamError, 200)}), so here is '
            'the last result from your phone:\n'
            '${AgentGuards.shorten(lastObservation, 1500)}',
          );
        }
        stepStopwatch.stop();
        debugPrint('[agent] step ${step + 1} model=${modelElapsedMs}ms tool=<none> 0ms total=${stepStopwatch.elapsedMilliseconds}ms');
        break;
      }

      final assistantMessage = ChatMessage(
        id: _uuid.v4(),
        role: MessageRole.assistant,
        content: textBuffer.toString(),
        toolCalls: toolCalls,
        createdAt: DateTime.now(),
      );
      messages.add(assistantMessage);

      // No tool calls → final answer.
      if (toolCalls.isEmpty) {
        yield AgentAssistantMessageEvent(assistantMessage);
        stepStopwatch.stop();
        debugPrint('[agent] step ${step + 1} model=${modelElapsedMs}ms tool=<none> 0ms total=${stepStopwatch.elapsedMilliseconds}ms');
        break;
      }

      yield AgentStatusEvent('Executing ${toolCalls.length} tool '
          'call${toolCalls.length > 1 ? 's' : ''}…');

      for (final call in toolCalls) {
        if (cancelToken?.isCancelled ?? false) {
          cancelled = true;
          break;
        }

        yield AgentToolCallStartedEvent(call);
        final tool = tools
            .where((t) =>
                t.name == call.name ||
                t.name.endsWith('__${call.name}') ||
                call.name.endsWith('__${t.name}'))
            .firstOrNull;

        String observation;
        var isError = false;

        if (tool == null) {
          observation = 'Error: unknown tool "${call.name}".';
          isError = true;
        } else {
          // --- Confirmation gate ---
          final needsConfirm = !approved.contains(tool.name) &&
              (forceConfirm.contains(tool.name) ||
                  switch (policy) {
                    ConfirmationPolicy.alwaysAsk => true,
                    ConfirmationPolicy.destructiveOnly =>
                      tool.risk != ToolRisk.safe,
                    ConfirmationPolicy.autonomous => false,
                  });

          if (needsConfirm) {
            final decision = await requestConfirmation(tool, call);
            switch (decision) {
              case ConfirmResult.allowAlways:
                approved.add(tool.name);
              case ConfirmResult.allow:
                break;
              case ConfirmResult.deny:
                observation =
                    'The user denied permission to run "${tool.name}". '
                    'Do not retry; explain the limitation instead.';
                isError = true;
                yield AgentToolCallDeniedEvent(call);
                messages.add(ChatMessage(
                  id: _uuid.v4(),
                  role: MessageRole.tool,
                  content: observation,
                  toolCallId: call.id,
                  toolName: call.name,
                  createdAt: DateTime.now(),
                ));
                continue;
            }
          }

          // --- Execute ---
          try {
            final args = _decodeArgs(call.argumentsJson);
            final toolStopwatch = Stopwatch()..start();
            try {
              observation = await tool.run(args);
            } finally {
              toolStopwatch.stop();
              toolElapsedMs += toolStopwatch.elapsedMilliseconds;
              stepToolNames.add(tool.name);
            }
          } catch (e) {
            observation = 'Error running ${tool.name}: $e';
            isError = true;
          }
        }

        yield AgentToolCallCompletedEvent(call, observation, isError);
        messages.add(ChatMessage(
          id: _uuid.v4(),
          role: MessageRole.tool,
          content: observation,
          toolCallId: call.id,
          toolName: call.name,
          createdAt: DateTime.now(),
        ));
        lastObservation = observation;
        final stop = guard.record(call.name, observation, isError: isError);
        if (stop != null) {
          stopReason = stop;
          break;
        }
      }

      stepStopwatch.stop();
      final toolLabel = stepToolNames.isEmpty ? '<none>' : stepToolNames.join('+');
      debugPrint('[agent] step ${step + 1} model=${modelElapsedMs}ms tool=$toolLabel ${toolElapsedMs}ms total=${stepStopwatch.elapsedMilliseconds}ms');
      if (cancelled) break;
      if (stopReason != null) break;
    }

    // If loop finished and the last message was a tool result (i.e. model hasn't synthesized a conclusion),
    // request a final synthesis step without tools so the agent never finishes silently!
    if (!cancelled &&
        !aborted &&
        stopReason == null &&
        messages.isNotEmpty &&
        messages.last.role == MessageRole.tool) {
      yield const AgentStatusEvent('Summarizing actions…');
      final finalBuffer = StringBuffer();
      try {
        await for (final event in provider.streamMessage(ChatRequest(
          messages: messages,
          model: model,
          params: params,
          tools: const [],
          cancelToken: cancelToken,
        ))) {
          if (event is TextDeltaEvent) {
            finalBuffer.write(event.text);
            yield AgentTextDeltaEvent(event.text);
          }
        }
        if (finalBuffer.isNotEmpty) {
          final summaryMessage = ChatMessage(
            id: _uuid.v4(),
            role: MessageRole.assistant,
            content: finalBuffer.toString(),
            createdAt: DateTime.now(),
          );
          yield AgentAssistantMessageEvent(summaryMessage);
        }
      } catch (_) {}
    }

    if (stopReason != null) {
      final stopText = 'Stopped: $stopReason';
      yield AgentTextDeltaEvent('\n\n$stopText');
      yield AgentAssistantMessageEvent(ChatMessage(
        id: _uuid.v4(),
        role: MessageRole.assistant,
        content: stopText,
        createdAt: DateTime.now(),
      ));
    }

    runStopwatch.stop();
    debugPrint('[agent] run finished steps=$completedSteps total=${runStopwatch.elapsedMilliseconds}ms');
    yield AgentRunFinishedEvent(cancelled);
  }

  static Map<String, dynamic> _decodeArgs(String json) {
    try {
      final decoded = jsonDecode(json);
      return decoded is Map<String, dynamic> ? decoded : const {};
    } on FormatException {
      return const {};
    }
  }
}

