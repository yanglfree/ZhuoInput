import { inputMethodEngine } from '@kit.IMEKit';
import { ImeConstants } from '../constants/ImeConstants';
import { EngineKeyOutcome } from '../models/ImeModels';
import { Logger } from '../utils/Logger';
import { EngineBridgeService } from './EngineBridgeService';

export class KeyboardControllerService {
  private readonly engineBridge: EngineBridgeService;
  private textInputClient: inputMethodEngine.TextInputClient | undefined = undefined;
  private onOutcomeListener: ((outcome: EngineKeyOutcome) => void) | undefined = undefined;

  constructor(engineBridge: EngineBridgeService) {
    this.engineBridge = engineBridge;
  }

  public attachClient(client: inputMethodEngine.TextInputClient): void {
    this.textInputClient = client;
  }

  public detachClient(): void {
    this.textInputClient = undefined;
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

  private applyOutcome(outcome: EngineKeyOutcome): void {
    if (this.textInputClient !== undefined) {
      try {
        if (outcome.hasCommit && outcome.commitText.length > 0) {
          this.textInputClient.insertText(outcome.commitText);
        }
        this.textInputClient.setPreviewText(outcome.preeditText, {
          start: 0,
          end: outcome.preeditCaretUtf16
        });
      } catch (err) {
        Logger.error(`Failed to update TextInputClient: ${(err as Error).message}`);
      }
    }
    if (this.onOutcomeListener !== undefined) {
      this.onOutcomeListener(outcome);
    }
  }
}
