import { CandidateBarComponent } from '../components/CandidateBarComponent';
import { ExpandedCandidatePanelComponent } from '../components/ExpandedCandidatePanelComponent';
import { HandwritingPadComponent } from '../components/HandwritingPadComponent';
import { KeyCapComponent } from '../components/KeyCapComponent';
import {
  EmojiPanelComponent,
  LayoutPickerPanelComponent,
  QuickMenuPanelComponent,
  SymbolPanelComponent,
  VoicePanelComponent
} from '../components/KeyboardOverlayPanelsComponent';
import { ImeConstants, T9KeyDef } from '../constants/ImeConstants';
import { ImeTheme } from '../constants/ImeTheme';
import {
  KeyboardPanelMode,
  KeyboardUiState,
  SoftKeyboardLayout,
  VoiceStatusKind
} from '../models/ImeModels';
import { KeyboardViewModel } from '../viewmodels/KeyboardViewModel';

@Entry
@Component
struct SoftKeyboardPage {
  @State private uiState: KeyboardUiState = {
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

  private viewModel: KeyboardViewModel | undefined = undefined;

  aboutToAppear(): void {
    const vm: KeyboardViewModel | undefined = AppStorage.get<KeyboardViewModel>(
      ImeConstants.STORAGE_KEY_VIEW_MODEL
    );
    if (vm !== undefined) {
      this.viewModel = vm;
      vm.subscribe((next: KeyboardUiState): void => {
        this.uiState = next;
      });
    }
  }

  build() {
    Column({ space: 4 }) {
      CandidateBarComponent({
        candidates: this.uiState.candidates,
        highlightedIndex: this.uiState.highlightedIndex,
        preeditText: this.uiState.preeditText,
        isTraditional: this.uiState.isTraditional,
        panelMode: this.uiState.panelMode,
        isDictReady: this.uiState.isDictReady,
        onSelectCandidate: (idx: number): void => {
          this.viewModel?.onCandidateTap(idx);
        },
        onToggleExpand: (): void => {
          this.viewModel?.onTogglePanelMode(KeyboardPanelMode.EXPANDED);
        },
        onOpenQuickMenu: (): void => {
          this.viewModel?.onTogglePanelMode(KeyboardPanelMode.QUICK_MENU);
        },
        onOpenEmoji: (): void => {
          this.viewModel?.onTogglePanelMode(KeyboardPanelMode.EMOJI);
        },
        onOpenLayoutPicker: (): void => {
          this.viewModel?.onTogglePanelMode(KeyboardPanelMode.LAYOUT_PICKER);
        },
        onOpenVoice: (): void => {
          this.viewModel?.onTogglePanelMode(KeyboardPanelMode.VOICE);
        },
        onToggleCharset: (): void => {
          this.viewModel?.onToggleCharsetTap();
        },
        onHideKeyboard: (): void => {
          this.viewModel?.onHideKeyboardTap();
        }
      })

      if (this.uiState.panelMode === KeyboardPanelMode.EXPANDED) {
        ExpandedCandidatePanelComponent({
          candidates: this.uiState.expandedCandidates,
          showT9Rail: this.uiState.layoutMode === SoftKeyboardLayout.T9,
          t9Syllables: this.uiState.t9Syllables,
          activeT9Syllable: this.uiState.activeT9Syllable,
          isSingleCharOnly: this.uiState.isExpandedSingleCharOnly,
          canFilterSingleChar: this.uiState.canFilterSingleChar,
          onSelectCandidate: (globalIdx: number): void => {
            this.viewModel?.onExpandedCandidateTap(globalIdx);
          },
          onSuppressCandidate: (globalIdx: number): void => {
            this.viewModel?.onSuppressCandidateTap(globalIdx);
          },
          onT9SyllableTap: (syl: string): void => {
            this.viewModel?.onT9SyllableTap(syl);
          },
          onClose: (): void => {
            this.viewModel?.onReturnToLetters();
          },
          onBackspace: (): void => {
            this.viewModel?.onBackspaceTap();
          },
          onReset: (): void => {
            this.viewModel?.onResetCompositionTap();
          },
          onToggleSingleChar: (): void => {
            this.viewModel?.onToggleExpandedSingleCharOnly();
          }
        })
      } else if (this.uiState.panelMode === KeyboardPanelMode.QUICK_MENU) {
        QuickMenuPanelComponent({
          isChineseMode: this.uiState.isChineseMode,
          isChinesePunct: this.uiState.isChinesePunct,
          isTraditional: this.uiState.isTraditional,
          onToggleMode: (): void => {
            this.viewModel?.onToggleModeTap();
          },
          onTogglePunctuation: (): void => {
            this.viewModel?.onTogglePunctuationTap();
          },
          onToggleCharset: (): void => {
            this.viewModel?.onToggleCharsetTap();
          },
          onOpenSymbols: (): void => {
            this.viewModel?.onTogglePanelMode(KeyboardPanelMode.SYMBOLS);
          },
          onSelectLayout: (layout: SoftKeyboardLayout): void => {
            this.viewModel?.onSelectLayout(layout);
          },
          onClose: (): void => {
            this.viewModel?.onReturnToLetters();
          }
        })
      } else if (this.uiState.panelMode === KeyboardPanelMode.LAYOUT_PICKER) {
        LayoutPickerPanelComponent({
          currentLayout: this.uiState.layoutMode,
          onSelectLayout: (layout: SoftKeyboardLayout): void => {
            this.viewModel?.onSelectLayout(layout);
          },
          onClose: (): void => {
            this.viewModel?.onReturnToLetters();
          }
        })
      } else if (this.uiState.panelMode === KeyboardPanelMode.EMOJI) {
        EmojiPanelComponent({
          onSelectEmoji: (emoji: string): void => {
            this.viewModel?.onDirectSymbolTap(emoji);
          },
          onClose: (): void => {
            this.viewModel?.onReturnToLetters();
          }
        })
      } else if (this.uiState.panelMode === KeyboardPanelMode.SYMBOLS) {
        SymbolPanelComponent({
          onSelectSymbol: (sym: string): void => {
            this.viewModel?.onDirectSymbolTap(sym);
          },
          onClose: (): void => {
            this.viewModel?.onReturnToLetters();
          }
        })
      } else if (this.uiState.panelMode === KeyboardPanelMode.VOICE) {
        VoicePanelComponent({
          isListening: this.uiState.isVoiceListening,
          statusKind: this.uiState.voiceStatusKind,
          transcript: this.uiState.voiceTranscript,
          onToggleVoice: (): void => {
            this.viewModel?.onToggleVoiceAction();
          },
          onClose: (): void => {
            this.viewModel?.onReturnToLetters();
          }
        })
      } else {
        this.buildPrimaryDeck();
        this.buildBottomActionRow();
      }
    }
    .width('100%')
    .backgroundColor(ImeTheme.BG_KEYBOARD)
  }

  @Builder
  private buildPrimaryDeck() {
    if (this.uiState.layoutMode === SoftKeyboardLayout.QWERTY) {
      this.buildQwertyKeys();
    } else if (this.uiState.layoutMode === SoftKeyboardLayout.T9) {
      this.buildT9Deck();
    } else {
      HandwritingPadComponent({
        hasCandidates: this.uiState.candidates.length > 0,
        onRecognize: (xyPoints: number[], strokeLengths: number[]): void => {
          this.viewModel?.onHandwritingRecognize(xyPoints, strokeLengths);
        },
        onAutoCommitTop: (): void => {
          this.viewModel?.onHandwritingCommitAt(0);
        },
        onClear: (): void => {
          this.viewModel?.onHandwritingClear();
        },
        onInsertPunct: (punct: string): void => {
          this.viewModel?.onHandwritingPunctTap(punct);
        },
        onBackspace: (): void => {
          this.viewModel?.onBackspaceTap();
        }
      })
    }
  }

  @Builder
  private buildBottomActionRow() {
    Row({ space: 6 }) {
      Button($r('app.string.key_symbols'))
        .height(42)
        .backgroundColor(ImeTheme.BG_ACTION_KEY)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .onClick((): void => {
          this.viewModel?.onTogglePanelMode(KeyboardPanelMode.SYMBOLS);
        })

      Button(this.uiState.isChineseMode ? $r('app.string.mode_zh') : $r('app.string.mode_en'))
        .height(42)
        .backgroundColor(ImeTheme.BG_ACTION_KEY)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .onClick((): void => {
          this.viewModel?.onToggleModeTap();
        })

      Button($r('app.string.key_space'))
        .height(42)
        .layoutWeight(1)
        .backgroundColor(ImeTheme.BG_KEY)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .onClick((): void => {
          this.viewModel?.onSpaceTap();
        })

      Button($r('app.string.key_backspace'))
        .height(42)
        .backgroundColor(ImeTheme.BG_ACTION_KEY)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .onClick((): void => {
          this.viewModel?.onBackspaceTap();
        })

      Button($r('app.string.key_enter'))
        .height(42)
        .backgroundColor(ImeTheme.ACCENT_BLUE)
        .fontColor(ImeTheme.TEXT_ON_ACCENT)
        .onClick((): void => {
          this.viewModel?.onEnterTap();
        })
    }
    .width('100%')
    .padding({ left: 6, right: 6, bottom: 8 })
  }

  @Builder
  private buildQwertyKeys() {
    Column({ space: 6 }) {
      ForEach(
        ImeConstants.QWERTY_ROWS,
        (row: string[]) => {
          Row({ space: 4 }) {
            ForEach(
              row,
              (letter: string) => {
                KeyCapComponent({
                  label: letter.toUpperCase(),
                  onTap: (): void => {
                    this.viewModel?.onCharacterTap(letter);
                  }
                })
              },
              (letter: string): string => letter
            )
          }
          .width('100%')
          .padding({ left: 4, right: 4 })
        },
        (row: string[]): string => row.join('')
      )
    }
    .width('100%')
  }

  @Builder
  private buildT9Deck() {
    Row({ space: 6 }) {
      if (this.uiState.t9Syllables.length > 0) {
        List() {
          ForEach(
            this.uiState.t9Syllables,
            (syl: string) => {
              ListItem() {
                Text(syl)
                  .width('100%')
                  .height(36)
                  .textAlign(TextAlign.Center)
                  .fontSize(14)
                  .fontWeight(syl === this.uiState.activeT9Syllable ? FontWeight.Bold : FontWeight.Normal)
                  .fontColor(syl === this.uiState.activeT9Syllable ? ImeTheme.TEXT_ON_ACCENT : ImeTheme.TEXT_PRIMARY)
                  .backgroundColor(syl === this.uiState.activeT9Syllable ? ImeTheme.ACCENT_BLUE : ImeTheme.BG_RAIL)
                  .borderRadius(6)
                  .onClick((): void => {
                    this.viewModel?.onT9SyllableTap(syl);
                  })
              }
              .margin({ bottom: 3 })
            },
            (syl: string): string => syl
          )
        }
        .width(54)
        .height(152)
      }

      Grid() {
        ForEach(
          ImeConstants.T9_KEYS,
          (item: T9KeyDef) => {
            GridItem() {
              KeyCapComponent({
                label: item.digit,
                subLabel: item.letters,
                onTap: (): void => {
                  this.viewModel?.onCharacterTap(item.digit);
                }
              })
            }
          },
          (item: T9KeyDef): string => item.digit
        )
      }
      .columnsTemplate('1fr 1fr 1fr')
      .columnsGap(6)
      .rowsGap(6)
      .layoutWeight(1)
      .height(152)
    }
    .width('100%')
    .padding({ left: 6, right: 6 })
  }
}
