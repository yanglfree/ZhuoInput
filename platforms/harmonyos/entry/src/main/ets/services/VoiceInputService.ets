import { speechRecognizer } from '@kit.CoreSpeechKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Logger } from '../utils/Logger';

export interface VoiceRecognitionCallbacks {
  onListeningChanged: (isListening: boolean) => void;
  onPartialResult: (text: string) => void;
  onFinalResult: (text: string) => void;
  onUnavailable: () => void;
}

export class VoiceInputService {
  private asrEngine: speechRecognizer.SpeechRecognitionEngine | undefined = undefined;
  private isListening: boolean = false;
  private sessionSeq: number = 0;

  public startListening(callbacks: VoiceRecognitionCallbacks): void {
    if (this.isListening) {
      this.stopListening(callbacks);
      return;
    }
    const extraParams: Record<string, Object> = {
      'locate': 'CN',
      'recognizerMode': 'short'
    };
    const initParams: speechRecognizer.CreateEngineParams = {
      language: 'zh-CN',
      online: 1,
      extraParams: extraParams
    };

    try {
      speechRecognizer.createEngine(
        initParams,
        (err: BusinessError, engine: speechRecognizer.SpeechRecognitionEngine): void => {
          if (err !== undefined && err !== null) {
            Logger.error(`Voice createEngine failed: ${err.code} ${err.message}`);
            this.isListening = false;
            callbacks.onListeningChanged(false);
            callbacks.onUnavailable();
            return;
          }
          this.asrEngine = engine;
          this.beginSession(engine, callbacks);
        }
      );
    } catch (err) {
      Logger.error(`Voice createEngine threw: ${(err as Error).message}`);
      this.isListening = false;
      callbacks.onListeningChanged(false);
      callbacks.onUnavailable();
    }
  }

  public stopListening(callbacks?: VoiceRecognitionCallbacks): void {
    this.isListening = false;
    if (this.asrEngine !== undefined) {
      try {
        this.asrEngine.shutdown();
      } catch (err) {
        Logger.error(`Voice shutdown failed: ${(err as Error).message}`);
      }
      this.asrEngine = undefined;
    }
    if (callbacks !== undefined) {
      callbacks.onListeningChanged(false);
    }
  }

  public destroy(): void {
    this.stopListening();
  }

  private beginSession(
    engine: speechRecognizer.SpeechRecognitionEngine,
    callbacks: VoiceRecognitionCallbacks
  ): void {
    this.sessionSeq += 1;
    const sessionId: string = `zhuo_voice_${this.sessionSeq}`;
    const listener: speechRecognizer.RecognitionListener = {
      onStart: (_sid: string, _msg: string): void => {
        this.isListening = true;
        callbacks.onListeningChanged(true);
      },
      onEvent: (_sid: string, _code: number, _msg: string): void => {
        Logger.debug(`Voice event received for session ${sessionId}`);
      },
      onResult: (_sid: string, result: speechRecognizer.SpeechRecognitionResult): void => {
        if (result.result.length > 0) {
          if (result.isFinal) {
            callbacks.onFinalResult(result.result);
          } else {
            callbacks.onPartialResult(result.result);
          }
        }
      },
      onComplete: (_sid: string, _msg: string): void => {
        this.stopListening(callbacks);
      },
      onError: (_sid: string, errorCode: number, errorMessage: string): void => {
        Logger.error(`Voice recognition error ${errorCode}: ${errorMessage}`);
        this.stopListening(callbacks);
        callbacks.onUnavailable();
      }
    };

    try {
      engine.setListener(listener);
      const audioInfo: speechRecognizer.AudioInfo = {
        audioType: 'pcm',
        sampleRate: 16000,
        soundChannel: 1,
        sampleBit: 16
      };
      const startParams: speechRecognizer.StartParams = {
        sessionId: sessionId,
        audioInfo: audioInfo
      };
      engine.startListening(startParams);
    } catch (err) {
      Logger.error(`Voice startListening failed: ${(err as Error).message}`);
      this.stopListening(callbacks);
      callbacks.onUnavailable();
    }
  }
}
