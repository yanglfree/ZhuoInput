import { inputMethodEngine } from '@kit.IMEKit';
import { ImeConstants } from '../constants/ImeConstants';
import { EngineKeyOutcome } from '../models/ImeModels';
import { Logger } from '../utils/Logger';
import { EngineBridgeService } from './EngineBridgeService';

export class KeyboardControllerService {
  private readonly engineBridge: EngineBridgeService;
  private inputClient: inputMethodEngine.InputClient | undefined = undefined;
  private onOutcomeListener: ((outcome: EngineKeyOutcome) => void) | undefined = undefined;

  constructor(engineBridge: EngineBridgeService) {
    this.engineBridge = engineBridge;
  }

  public attachClient(client: inputMethodEngine.InputClient): void {
    this.inputClient = client;
  }

  public detachClient(): void {
    this.inputClient = undefined;
  }

  public setOutcomeListener(listener: (outcome: EngineKeyOutcome) => void): void {
    this.onOutcomeListener = listener;
  }

  public handleHardwareKey(kind: number, keycode: number, unicode: number, modifiers: number): boolean {
    const outcome: EngineKeyOutcome = this.engineBridge.processKey(kind, keycode, unicode, modifiers);
    this.applyOutcome(outcome);
    return outcome.consumed;
  }

  public handleVirtualKey(ch: string): void {
    const unicode: number = ch.length > 0 ? ch.charCodeAt(0) : 0;
    const outcome: EngineKeyOutcome = this.engineBridge.processKey(ImeConstants.KEY_EVENT_DOWN, 0, unicode, 0);
    this.applyOutcome(outcome);
  }

  public handleSpecialKey(keycode: number): void {
    const outcome: EngineKeyOutcome = this.engineBridge.processKey(ImeConstants.KEY_EVENT_DOWN, keycode, 0, 0);
    this.applyOutcome(outcome);
  }

  public selectCandidate(indexInPage: number): void {
    const outcome: EngineKeyOutcome = this.engineBridge.selectCandidate(indexInPage);
    this.applyOutcome(outcome);
  }

  public stepPage(forward: boolean): void {
    const outcome: EngineKeyOutcome = this.engineBridge.stepPage(forward);
    this.applyOutcome(outcome);
  }

  public toggleInputMode(): void {
    const outcome: EngineKeyOutcome = this.engineBridge.toggleInputMode();
    this.applyOutcome(outcome);
  }

  public setT9Mode(enabled: boolean): void {
    this.engineBridge.setT9Mode(enabled);
  }

  public recognizeHandwriting(xyPoints: number[], strokeLengths: number[]): EngineKeyOutcome {
    const outcome: EngineKeyOutcome = this.engineBridge.recognizeHandwriting(xyPoints, strokeLengths);
    this.applyOutcome(outcome);
    return outcome;
  }

  public commitHandwritingCandidate(globalIndex: number): EngineKeyOutcome {
    const outcome: EngineKeyOutcome = this.engineBridge.commitHandwritingCandidate(globalIndex);
    this.applyOutcome(outcome);
    return outcome;
  }

  public predictNext(contextText: string): EngineKeyOutcome {
    const outcome: EngineKeyOutcome = this.engineBridge.predictNext(contextText);
    this.applyOutcome(outcome);
    return outcome;
  }

  public resetSession(): void {
    this.engineBridge.resetSession();
  }

  private applyOutcome(outcome: EngineKeyOutcome): void {
    if (this.inputClient !== undefined) {
      try {
        if (outcome.hasCommit && outcome.commitText.length > 0) {
          this.inputClient.insertTextSync(outcome.commitText);
        }
        this.inputClient.setPreviewTextSync(outcome.preeditText, {
          start: 0,
          end: outcome.preeditCaretUtf16
        });
      } catch (err) {
        Logger.error(`Failed to update InputClient: ${(err as Error).message}`);
      }
    }
    if (this.onOutcomeListener !== undefined) {
      this.onOutcomeListener(outcome);
    }
  }
}
