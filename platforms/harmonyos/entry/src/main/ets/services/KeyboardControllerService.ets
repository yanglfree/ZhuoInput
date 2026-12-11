import { inputMethodEngine } from '@kit.IMEKit';
import { ImeConstants } from '../constants/ImeConstants';
import { CandidateItemModel, EngineKeyOutcome } from '../models/ImeModels';
import { Logger } from '../utils/Logger';
import { EngineBridgeService } from './EngineBridgeService';

export class KeyboardControllerService {
  private readonly engineBridge: EngineBridgeService;
  private inputClient: inputMethodEngine.InputClient | undefined = undefined;
  private keyboardController: inputMethodEngine.KeyboardController | undefined = undefined;
  private onOutcomeListener: ((outcome: EngineKeyOutcome) => void) | undefined = undefined;

  constructor(engineBridge: EngineBridgeService) {
    this.engineBridge = engineBridge;
  }

  public attachClient(
    client: inputMethodEngine.InputClient,
    kbController?: inputMethodEngine.KeyboardController
  ): void {
    this.inputClient = client;
    if (kbController !== undefined) {
      this.keyboardController = kbController;
    }
  }

  public detachClient(): void {
    this.inputClient = undefined;
    this.keyboardController = undefined;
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
    if (!outcome.consumed && ch.length > 0) {
      this.insertDirectText(ch);
      return;
    }
    this.applyOutcome(outcome);
  }

  public handleSpecialKey(keycode: number): void {
    const outcome: EngineKeyOutcome = this.engineBridge.processKey(ImeConstants.KEY_EVENT_DOWN, keycode, 0, 0);
    if (!outcome.consumed) {
      this.handleUnconsumedSpecialKey(keycode);
      return;
    }
    this.applyOutcome(outcome);
  }

  public insertDirectText(text: string): void {
    if (this.inputClient === undefined || text.length === 0) {
      return;
    }
    try {
      this.inputClient.insertTextSync(text);
    } catch (err) {
      Logger.error(`Failed to insert direct text: ${(err as Error).message}`);
    }
  }

  public hideKeyboard(): void {
    if (this.keyboardController === undefined) {
      return;
    }
    this.keyboardController.hide().catch((err: Error): void => {
      Logger.error(`Failed to hide keyboard: ${err.message}`);
    });
  }

  public selectCandidate(indexInPage: number): void {
    const outcome: EngineKeyOutcome = this.engineBridge.selectCandidate(indexInPage);
    this.applyOutcome(outcome);
  }

  public selectCandidateAt(globalIndex: number): void {
    const outcome: EngineKeyOutcome = this.engineBridge.selectCandidateAt(globalIndex);
    this.applyOutcome(outcome);
  }

  public suppressCandidateAt(globalIndex: number): void {
    const outcome: EngineKeyOutcome = this.engineBridge.suppressCandidateAt(globalIndex);
    this.applyOutcome(outcome);
  }

  public peekCandidates(offset: number, limit: number): CandidateItemModel[] {
    return this.engineBridge.peekCandidates(offset, limit);
  }

  public getT9Syllables(): string[] {
    return this.engineBridge.getT9Syllables();
  }

  public filterT9Syllable(syllable: string): void {
    const outcome: EngineKeyOutcome = this.engineBridge.filterT9Syllable(syllable);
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

  public toggleCharset(): void {
    const outcome: EngineKeyOutcome = this.engineBridge.toggleCharset();
    this.applyOutcome(outcome);
  }

  public togglePunctuation(): void {
    const outcome: EngineKeyOutcome = this.engineBridge.togglePunctuation();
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

  private handleUnconsumedSpecialKey(keycode: number): void {
    if (this.inputClient === undefined) {
      return;
    }
    try {
      if (keycode === ImeConstants.KEYCODE_BACKSPACE) {
        this.inputClient.deleteForwardSync(1);
      } else if (keycode === ImeConstants.KEYCODE_SPACE) {
        this.inputClient.insertTextSync(' ');
      } else if (keycode === ImeConstants.KEYCODE_ENTER) {
        this.inputClient.insertTextSync('\n');
      }
    } catch (err) {
      Logger.error(`Failed to forward special key: ${(err as Error).message}`);
    }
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
