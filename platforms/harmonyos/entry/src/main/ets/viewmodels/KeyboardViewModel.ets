import { ImeConstants } from '../constants/ImeConstants';
import {
  CandidateItemModel,
  EngineKeyOutcome,
  KeyboardPanelMode,
  KeyboardUiState,
  SoftKeyboardLayout,
  VoiceStatusKind
} from '../models/ImeModels';
import { KeyboardControllerService } from '../services/KeyboardControllerService';
import { VoiceInputService, VoiceRecognitionCallbacks } from '../services/VoiceInputService';

export class KeyboardViewModel {
  private readonly controller: KeyboardControllerService;
  private readonly voiceService: VoiceInputService = new VoiceInputService();
  private state: KeyboardUiState;
  private allExpandedCandidates: CandidateItemModel[] = [];
  private onStateChange: ((next: KeyboardUiState) => void) | undefined = undefined;
  private isHandwritingOrAssoc: boolean = false;

  constructor(controller: KeyboardControllerService) {
    this.controller = controller;
    this.state = this.createInitialState();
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

  public onDirectSymbolTap(sym: string): void {
    this.controller.insertDirectText(sym);
  }

  public onBackspaceTap(): void {
    if (this.isHandwritingOrAssoc && this.state.panelMode === KeyboardPanelMode.EXPANDED) {
      this.onHandwritingClear();
      return;
    }
    this.controller.handleSpecialKey(ImeConstants.KEYCODE_BACKSPACE);
  }

  public onResetCompositionTap(): void {
    if (this.isHandwritingOrAssoc) {
      this.onHandwritingClear();
      return;
    }
    this.controller.handleSpecialKey(ImeConstants.KEYCODE_ESCAPE);
  }

  public onSpaceTap(): void {
    this.controller.handleSpecialKey(ImeConstants.KEYCODE_SPACE);
  }

  public onEnterTap(): void {
    this.controller.handleSpecialKey(ImeConstants.KEYCODE_ENTER);
  }

  public onCandidateTap(indexInPage: number): void {
    if (this.isHandwritingOrAssoc) {
      this.onHandwritingCommitAt(indexInPage);
      return;
    }
    this.controller.selectCandidate(indexInPage);
  }

  public onExpandedCandidateTap(globalIndex: number): void {
    if (this.isHandwritingOrAssoc) {
      this.state = this.copyState({
        panelMode: KeyboardPanelMode.LETTERS,
        isExpandedSingleCharOnly: false
      });
      this.onHandwritingCommitAt(globalIndex);
      return;
    }
    this.state = this.copyState({
      panelMode: KeyboardPanelMode.LETTERS,
      isExpandedSingleCharOnly: false
    });
    this.controller.selectCandidateAt(globalIndex);
  }

  public onSuppressCandidateTap(globalIndex: number): void {
    this.controller.suppressCandidateAt(globalIndex);
  }

  public onT9SyllableTap(syllable: string): void {
    const nextActive: string = this.state.activeT9Syllable === syllable ? '' : syllable;
    this.state = this.copyState({ activeT9Syllable: nextActive });
    this.controller.filterT9Syllable(syllable);
  }

  public onPageStep(forward: boolean): void {
    this.controller.stepPage(forward);
  }

  public onToggleModeTap(): void {
    this.controller.toggleInputMode();
  }

  public onToggleCharsetTap(): void {
    this.controller.toggleCharset();
  }

  public onTogglePunctuationTap(): void {
    this.controller.togglePunctuation();
  }

  public onHideKeyboardTap(): void {
    this.voiceService.stopListening();
    this.controller.hideKeyboard();
  }

  public onTogglePanelMode(target: KeyboardPanelMode): void {
    if (this.state.panelMode === KeyboardPanelMode.VOICE && target !== KeyboardPanelMode.VOICE) {
      this.voiceService.stopListening();
    }
    const nextMode: KeyboardPanelMode = this.state.panelMode === target
      ? KeyboardPanelMode.LETTERS
      : target;
    if (nextMode === KeyboardPanelMode.EXPANDED) {
      this.refreshExpandedCandidates(false);
    } else {
      this.state = this.copyState({
        panelMode: nextMode,
        isExpandedSingleCharOnly: false,
        isVoiceListening: false
      });
      this.emitState();
    }
  }

  public onReturnToLetters(): void {
    if (this.state.panelMode === KeyboardPanelMode.VOICE) {
      this.voiceService.stopListening();
    }
    this.state = this.copyState({
      panelMode: KeyboardPanelMode.LETTERS,
      isExpandedSingleCharOnly: false,
      isVoiceListening: false
    });
    this.emitState();
  }

  public onToggleExpandedSingleCharOnly(): void {
    if (!this.state.canFilterSingleChar) {
      return;
    }
    const nextSingleOnly: boolean = !this.state.isExpandedSingleCharOnly;
    const displayList: CandidateItemModel[] = this.computeDisplayExpanded(
      this.allExpandedCandidates,
      nextSingleOnly
    );
    this.state = this.copyState({
      isExpandedSingleCharOnly: nextSingleOnly,
      expandedCandidates: displayList
    });
    this.emitState();
  }

  public onSelectLayout(nextLayout: SoftKeyboardLayout): void {
    this.voiceService.stopListening();
    this.isHandwritingOrAssoc = false;
    this.allExpandedCandidates = [];
    this.controller.setT9Mode(nextLayout === SoftKeyboardLayout.T9);
    this.controller.resetSession();
    this.state = this.copyState({
      preeditText: '',
      candidates: [],
      highlightedIndex: 0,
      hasPrevPage: false,
      hasNextPage: false,
      layoutMode: nextLayout,
      panelMode: KeyboardPanelMode.LETTERS,
      t9Syllables: [],
      activeT9Syllable: '',
      expandedCandidates: [],
      isExpandedSingleCharOnly: false,
      canFilterSingleChar: false,
      isVoiceListening: false
    });
    this.emitState();
  }

  public onToggleVoiceAction(): void {
    const callbacks: VoiceRecognitionCallbacks = {
      onListeningChanged: (listening: boolean): void => {
        this.state = this.copyState({
          isVoiceListening: listening,
          voiceStatusKind: listening ? VoiceStatusKind.LISTENING : VoiceStatusKind.IDLE
        });
        this.emitState();
      },
      onPartialResult: (text: string): void => {
        this.state = this.copyState({
          voiceTranscript: text,
          voiceStatusKind: VoiceStatusKind.LISTENING
        });
        this.emitState();
      },
      onFinalResult: (text: string): void => {
        this.controller.insertDirectText(text);
        this.state = this.copyState({
          isVoiceListening: false,
          voiceTranscript: text,
          voiceStatusKind: VoiceStatusKind.IDLE
        });
        this.emitState();
      },
      onUnavailable: (): void => {
        this.state = this.copyState({
          isVoiceListening: false,
          voiceStatusKind: VoiceStatusKind.UNAVAILABLE
        });
        this.emitState();
      }
    };
    if (this.state.isVoiceListening) {
      this.voiceService.stopListening(callbacks);
    } else {
      this.state = this.copyState({ voiceTranscript: '' });
      this.voiceService.startListening(callbacks);
    }
  }

  public onHandwritingRecognize(xyPoints: number[], strokeLengths: number[]): void {
    this.isHandwritingOrAssoc = true;
    this.controller.recognizeHandwriting(xyPoints, strokeLengths);
  }

  public onHandwritingCommitAt(globalIndex: number): void {
    const outcome: EngineKeyOutcome = this.controller.commitHandwritingCandidate(globalIndex);
    if (outcome.hasCommit && outcome.commitText.length > 0) {
      this.isHandwritingOrAssoc = true;
      this.controller.predictNext(outcome.commitText);
    } else {
      this.isHandwritingOrAssoc = false;
    }
  }

  public onHandwritingClear(): void {
    this.isHandwritingOrAssoc = false;
    this.allExpandedCandidates = [];
    this.controller.resetSession();
    this.state = this.copyState({
      preeditText: '',
      candidates: [],
      highlightedIndex: 0,
      hasPrevPage: false,
      hasNextPage: false,
      panelMode: KeyboardPanelMode.LETTERS,
      expandedCandidates: [],
      isExpandedSingleCharOnly: false,
      canFilterSingleChar: false
    });
    this.emitState();
  }

  public onHandwritingPunctTap(punct: string): void {
    this.isHandwritingOrAssoc = false;
    this.controller.insertDirectText(punct);
  }

  public setDictReady(ready: boolean): void {
    this.state = this.copyState({ isDictReady: ready });
    this.emitState();
  }

  public destroy(): void {
    this.voiceService.destroy();
  }

  private refreshExpandedCandidates(preserveSingleFilter: boolean): void {
    this.allExpandedCandidates = this.controller.peekCandidates(0, ImeConstants.MAX_EXPANDED_PEEK);
    const singleCount: number = this.countSingleChars(this.allExpandedCandidates);
    const canFilter: boolean = singleCount > 0 && singleCount < this.allExpandedCandidates.length;
    const singleOnly: boolean = preserveSingleFilter && canFilter && this.state.isExpandedSingleCharOnly;
    const displayList: CandidateItemModel[] = this.computeDisplayExpanded(
      this.allExpandedCandidates,
      singleOnly
    );
    this.state = this.copyState({
      panelMode: KeyboardPanelMode.EXPANDED,
      expandedCandidates: displayList,
      isExpandedSingleCharOnly: singleOnly,
      canFilterSingleChar: canFilter
    });
    this.emitState();
  }

  private countSingleChars(items: CandidateItemModel[]): number {
    let count: number = 0;
    for (let i: number = 0; i < items.length; i += 1) {
      if (items[i].text.length === 1 && items[i].comment !== '英文') {
        count += 1;
      }
    }
    return count;
  }

  private computeDisplayExpanded(
    items: CandidateItemModel[],
    singleCharOnly: boolean
  ): CandidateItemModel[] {
    if (!singleCharOnly) {
      return items;
    }
    const filtered: CandidateItemModel[] = [];
    for (let i: number = 0; i < items.length; i += 1) {
      if (items[i].text.length === 1 && items[i].comment !== '英文') {
        filtered.push(items[i]);
      }
    }
    return filtered;
  }

  private syncFromOutcome(outcome: EngineKeyOutcome): void {
    if (outcome.preeditText.length > 0) {
      this.isHandwritingOrAssoc = false;
    }
    const hasCandidates: boolean = outcome.preeditText.length > 0 || outcome.candidates.length > 0;
    const t9Syllables: string[] = this.state.layoutMode === SoftKeyboardLayout.T9
      && outcome.preeditText.length > 0
      ? this.controller.getT9Syllables()
      : [];
    const activeSyl: string = t9Syllables.length > 0 ? this.state.activeT9Syllable : '';
    const stayExpanded: boolean = this.state.panelMode === KeyboardPanelMode.EXPANDED && hasCandidates;
    const nextPanelMode: KeyboardPanelMode = stayExpanded
      ? KeyboardPanelMode.EXPANDED
      : (this.state.panelMode === KeyboardPanelMode.EXPANDED
        ? KeyboardPanelMode.LETTERS
        : this.state.panelMode);

    let displayExpanded: CandidateItemModel[] = [];
    let singleOnly: boolean = false;
    let canFilter: boolean = false;
    if (stayExpanded) {
      this.allExpandedCandidates = this.controller.peekCandidates(0, ImeConstants.MAX_EXPANDED_PEEK);
      const singleCount: number = this.countSingleChars(this.allExpandedCandidates);
      canFilter = singleCount > 0 && singleCount < this.allExpandedCandidates.length;
      singleOnly = canFilter && this.state.isExpandedSingleCharOnly;
      displayExpanded = this.computeDisplayExpanded(this.allExpandedCandidates, singleOnly);
    } else {
      this.allExpandedCandidates = [];
    }

    this.state = this.copyState({
      preeditText: outcome.preeditText,
      candidates: outcome.candidates,
      highlightedIndex: outcome.highlightedIndex,
      hasPrevPage: outcome.hasPrevPage,
      hasNextPage: outcome.hasNextPage,
      isChineseMode: outcome.isChineseMode,
      isChinesePunct: outcome.isChinesePunct,
      isTraditional: outcome.isTraditional,
      panelMode: nextPanelMode,
      t9Syllables: t9Syllables,
      activeT9Syllable: activeSyl,
      expandedCandidates: displayExpanded,
      isExpandedSingleCharOnly: singleOnly,
      canFilterSingleChar: canFilter,
      hudBadge: outcome.hudBadge
    });
    this.emitState();
  }

  private createInitialState(): KeyboardUiState {
    return {
      preeditText: '',
      candidates: [],
      highlightedIndex: 0,
      hasPrevPage: false,
      hasNextPage: false,
      isChineseMode: true,
      isChinesePunct: true,
      isTraditional: false,
      isDictReady: false,
      layoutMode: SoftKeyboardLayout.QWERTY,
      panelMode: KeyboardPanelMode.LETTERS,
      t9Syllables: [],
      activeT9Syllable: '',
      expandedCandidates: [],
      isExpandedSingleCharOnly: false,
      canFilterSingleChar: false,
      isVoiceListening: false,
      voiceStatusKind: VoiceStatusKind.IDLE,
      voiceTranscript: '',
      hudBadge: ''
    };
  }

  private copyState(patch: Partial<KeyboardUiState>): KeyboardUiState {
    return {
      preeditText: patch.preeditText !== undefined ? patch.preeditText : this.state.preeditText,
      candidates: patch.candidates !== undefined ? patch.candidates : this.state.candidates,
      highlightedIndex: patch.highlightedIndex !== undefined ? patch.highlightedIndex : this.state.highlightedIndex,
      hasPrevPage: patch.hasPrevPage !== undefined ? patch.hasPrevPage : this.state.hasPrevPage,
      hasNextPage: patch.hasNextPage !== undefined ? patch.hasNextPage : this.state.hasNextPage,
      isChineseMode: patch.isChineseMode !== undefined ? patch.isChineseMode : this.state.isChineseMode,
      isChinesePunct: patch.isChinesePunct !== undefined ? patch.isChinesePunct : this.state.isChinesePunct,
      isTraditional: patch.isTraditional !== undefined ? patch.isTraditional : this.state.isTraditional,
      isDictReady: patch.isDictReady !== undefined ? patch.isDictReady : this.state.isDictReady,
      layoutMode: patch.layoutMode !== undefined ? patch.layoutMode : this.state.layoutMode,
      panelMode: patch.panelMode !== undefined ? patch.panelMode : this.state.panelMode,
      t9Syllables: patch.t9Syllables !== undefined ? patch.t9Syllables : this.state.t9Syllables,
      activeT9Syllable: patch.activeT9Syllable !== undefined ? patch.activeT9Syllable : this.state.activeT9Syllable,
      expandedCandidates: patch.expandedCandidates !== undefined
        ? patch.expandedCandidates
        : this.state.expandedCandidates,
      isExpandedSingleCharOnly: patch.isExpandedSingleCharOnly !== undefined
        ? patch.isExpandedSingleCharOnly
        : this.state.isExpandedSingleCharOnly,
      canFilterSingleChar: patch.canFilterSingleChar !== undefined
        ? patch.canFilterSingleChar
        : this.state.canFilterSingleChar,
      isVoiceListening: patch.isVoiceListening !== undefined ? patch.isVoiceListening : this.state.isVoiceListening,
      voiceStatusKind: patch.voiceStatusKind !== undefined ? patch.voiceStatusKind : this.state.voiceStatusKind,
      voiceTranscript: patch.voiceTranscript !== undefined ? patch.voiceTranscript : this.state.voiceTranscript,
      hudBadge: patch.hudBadge !== undefined ? patch.hudBadge : this.state.hudBadge
    };
  }

  private emitState(): void {
    if (this.onStateChange !== undefined) {
      this.onStateChange(this.state);
    }
  }
}
