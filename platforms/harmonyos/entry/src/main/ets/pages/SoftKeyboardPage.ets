import { CandidateBarComponent } from '../components/CandidateBarComponent';
import { HandwritingPadComponent } from '../components/HandwritingPadComponent';
import { KeyCapComponent } from '../components/KeyCapComponent';
import { ImeConstants, T9KeyDef } from '../constants/ImeConstants';
import { ImeTheme } from '../constants/ImeTheme';
import { KeyboardUiState, SoftKeyboardLayout } from '../models/ImeModels';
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
    isDictReady: false,
    layoutMode: SoftKeyboardLayout.QWERTY,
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
    Column({ space: 6 }) {
      CandidateBarComponent({
        candidates: this.uiState.candidates,
        highlightedIndex: this.uiState.highlightedIndex,
        preeditText: this.uiState.preeditText,
        hasPrevPage: this.uiState.hasPrevPage,
        hasNextPage: this.uiState.hasNextPage,
        isDictReady: this.uiState.isDictReady,
        onSelectCandidate: (idx: number): void => {
          this.viewModel?.onCandidateTap(idx);
        },
        onPageStep: (forward: boolean): void => {
          this.viewModel?.onPageStep(forward);
        }
      })

      if (this.uiState.layoutMode === SoftKeyboardLayout.QWERTY) {
        this.buildQwertyKeys();
      } else if (this.uiState.layoutMode === SoftKeyboardLayout.T9) {
        this.buildT9Keys();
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

      Row({ space: 6 }) {
        Button(this.uiState.isChineseMode ? $r('app.string.mode_zh') : $r('app.string.mode_en'))
          .height(42)
          .backgroundColor(ImeTheme.BG_ACTION_KEY)
          .fontColor(ImeTheme.TEXT_PRIMARY)
          .onClick((): void => {
            this.viewModel?.onToggleModeTap();
          })

        Button(
          this.uiState.layoutMode === SoftKeyboardLayout.QWERTY
            ? $r('app.string.key_t9')
            : (this.uiState.layoutMode === SoftKeyboardLayout.T9
              ? $r('app.string.key_handwriting')
              : $r('app.string.key_qwerty'))
        )
          .height(42)
          .backgroundColor(ImeTheme.BG_ACTION_KEY)
          .fontColor(ImeTheme.TEXT_PRIMARY)
          .onClick((): void => {
            this.viewModel?.onToggleLayoutTap();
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
    .width('100%')
    .backgroundColor(ImeTheme.BG_KEYBOARD)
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
  private buildT9Keys() {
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
    .width('100%')
    .height(148)
    .padding({ left: 8, right: 8 })
  }
}
