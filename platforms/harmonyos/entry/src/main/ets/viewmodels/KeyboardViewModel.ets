import { ImeConstants } from '../constants/ImeConstants';
import { CandidateItemModel, EngineKeyOutcome, KeyboardUiState, SoftKeyboardLayout } from '../models/ImeModels';
import { KeyboardControllerService } from '../services/KeyboardControllerService';

export class KeyboardViewModel {
  private readonly controller: KeyboardControllerService;
  private state: KeyboardUiState;
  private onStateChange: ((next: KeyboardUiState) => void) | undefined = undefined;

  constructor(controller: KeyboardControllerService) {
    this.controller = controller;
    this.state = {
      preeditText: '',
      candidates: [],
      highlightedIndex: 0,
      hasPrevPage: false,
      hasNextPage: false,
      isChineseMode: true,
      isDictReady: false,
      layoutMode: SoftKeyboardLayout.QWERTY,
      hudBadge: ''
    };
    this.controller.setOutcomeListener((outcome: EngineKeyOutcome): void => {
      this.syncFromOutcome(outcome);
    });
  }

  public subscribe(listener: (next: KeyboardUiState) => void): void {
    this.onStateChange = listener;
    listener(this.state);
  }

  public getState(): KeyboardUiState {
    return this.state;
  }

  public onCharacterTap(ch: string): void {
    this.controller.handleVirtualKey(ch);
  }

  public onBackspaceTap(): void {
    this.controller.handleSpecialKey(ImeConstants.KEYCODE_BACKSPACE);
  }

  public onSpaceTap(): void {
    this.controller.handleSpecialKey(ImeConstants.KEYCODE_SPACE);
  }

  public onEnterTap(): void {
    this.controller.handleSpecialKey(ImeConstants.KEYCODE_ENTER);
  }

  public onCandidateTap(indexInPage: number): void {
    this.controller.selectCandidate(indexInPage);
  }

  public onPageStep(forward: boolean): void {
    this.controller.stepPage(forward);
  }

  public onToggleModeTap(): void {
    this.controller.toggleInputMode();
  }

  public onToggleLayoutTap(): void {
    const nextLayout: SoftKeyboardLayout = this.state.layoutMode === SoftKeyboardLayout.QWERTY
      ? SoftKeyboardLayout.T9
      : SoftKeyboardLayout.QWERTY;
    this.controller.setT9Mode(nextLayout === SoftKeyboardLayout.T9);
    this.state = {
      preeditText: '',
      candidates: [],
      highlightedIndex: 0,
      hasPrevPage: false,
      hasNextPage: false,
      isChineseMode: this.state.isChineseMode,
      isDictReady: this.state.isDictReady,
      layoutMode: nextLayout,
      hudBadge: this.state.hudBadge
    };
    this.emitState();
  }

  public setDictReady(ready: boolean): void {
    this.state = {
      preeditText: this.state.preeditText,
      candidates: this.state.candidates,
      highlightedIndex: this.state.highlightedIndex,
      hasPrevPage: this.state.hasPrevPage,
      hasNextPage: this.state.hasNextPage,
      isChineseMode: this.state.isChineseMode,
      isDictReady: ready,
      layoutMode: this.state.layoutMode,
      hudBadge: this.state.hudBadge
    };
    this.emitState();
  }

  private syncFromOutcome(outcome: EngineKeyOutcome): void {
    const cands: CandidateItemModel[] = outcome.candidates;
    this.state = {
      preeditText: outcome.preeditText,
      candidates: cands,
      highlightedIndex: outcome.highlightedIndex,
      hasPrevPage: outcome.hasPrevPage,
      hasNextPage: outcome.hasNextPage,
      isChineseMode: outcome.isChineseMode,
      isDictReady: this.state.isDictReady,
      layoutMode: this.state.layoutMode,
      hudBadge: outcome.hudBadge
    };
    this.emitState();
  }

  private emitState(): void {
    if (this.onStateChange !== undefined) {
      this.onStateChange(this.state);
    }
  }
}
