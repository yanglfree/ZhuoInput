import { ImeConstants } from '../constants/ImeConstants';
import { ImeTheme } from '../constants/ImeTheme';
import { SoftKeyboardLayout, VoiceStatusKind } from '../models/ImeModels';

@Component
export struct QuickMenuPanelComponent {
  @Prop isChineseMode: boolean = true;
  @Prop isChinesePunct: boolean = true;
  @Prop isTraditional: boolean = false;
  public onToggleMode: () => void = (): void => {};
  public onTogglePunctuation: () => void = (): void => {};
  public onToggleCharset: () => void = (): void => {};
  public onOpenSymbols: () => void = (): void => {};
  public onSelectLayout: (layout: SoftKeyboardLayout) => void = (): void => {};
  public onClose: () => void = (): void => {};

  build() {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        this.buildActionCard(
          this.isChineseMode ? $r('app.string.mode_zh') : $r('app.string.mode_en'),
          this.isChineseMode,
          (): void => {
            this.onToggleMode();
          }
        );
        this.buildActionCard(
          this.isChinesePunct ? $r('app.string.quick_punct_cn') : $r('app.string.quick_punct_en'),
          this.isChinesePunct,
          (): void => {
            this.onTogglePunctuation();
          }
        );
        this.buildActionCard(
          this.isTraditional ? $r('app.string.quick_charset_trad') : $r('app.string.quick_charset_simp'),
          this.isTraditional,
          (): void => {
            this.onToggleCharset();
          }
        );
      }
      .width('100%')
      .layoutWeight(1)

      Row({ space: 8 }) {
        this.buildActionCard($r('app.string.quick_symbols'), false, (): void => {
          this.onOpenSymbols();
        });
        this.buildActionCard($r('app.string.layout_t9_title'), false, (): void => {
          this.onSelectLayout(SoftKeyboardLayout.T9);
        });
        this.buildActionCard($r('app.string.layout_handwriting_title'), false, (): void => {
          this.onSelectLayout(SoftKeyboardLayout.HANDWRITING);
        });
      }
      .width('100%')
      .layoutWeight(1)

      Button($r('app.string.key_return'))
        .width('100%')
        .height(38)
        .fontSize(15)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .backgroundColor(ImeTheme.BG_ACTION_KEY)
        .onClick((): void => {
          this.onClose();
        })
    }
    .width('100%')
    .height(ImeConstants.NORMAL_DECK_HEIGHT_VP)
    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
  }

  @Builder
  private buildActionCard(label: Resource, isActive: boolean, onTap: () => void) {
    Button(label)
      .layoutWeight(1)
      .height('100%')
      .borderRadius(8)
      .fontSize(14)
      .fontColor(isActive ? ImeTheme.TEXT_ON_ACCENT : ImeTheme.TEXT_PRIMARY)
      .backgroundColor(isActive ? ImeTheme.ACCENT_BLUE : ImeTheme.BG_KEY)
      .onClick((): void => {
        onTap();
      })
  }
}

@Component
export struct LayoutPickerPanelComponent {
  @Prop currentLayout: SoftKeyboardLayout = SoftKeyboardLayout.QWERTY;
  public onSelectLayout: (layout: SoftKeyboardLayout) => void = (): void => {};
  public onClose: () => void = (): void => {};

  build() {
    Column({ space: 10 }) {
      Row({ space: 10 }) {
        this.buildLayoutCard(
          $r('app.string.layout_t9_title'),
          this.currentLayout === SoftKeyboardLayout.T9,
          (): void => {
            this.onSelectLayout(SoftKeyboardLayout.T9);
          }
        );
        this.buildLayoutCard(
          $r('app.string.layout_qwerty_title'),
          this.currentLayout === SoftKeyboardLayout.QWERTY,
          (): void => {
            this.onSelectLayout(SoftKeyboardLayout.QWERTY);
          }
        );
        this.buildLayoutCard(
          $r('app.string.layout_handwriting_title'),
          this.currentLayout === SoftKeyboardLayout.HANDWRITING,
          (): void => {
            this.onSelectLayout(SoftKeyboardLayout.HANDWRITING);
          }
        );
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ top: 14, bottom: 14 })

      Button($r('app.string.key_return'))
        .width('100%')
        .height(38)
        .fontSize(15)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .backgroundColor(ImeTheme.BG_ACTION_KEY)
        .onClick((): void => {
          this.onClose();
        })
    }
    .width('100%')
    .height(ImeConstants.NORMAL_DECK_HEIGHT_VP)
    .padding({ left: 8, right: 8, top: 6, bottom: 6 })
  }

  @Builder
  private buildLayoutCard(label: Resource, isSelected: boolean, onTap: () => void) {
    Button(label)
      .layoutWeight(1)
      .height('100%')
      .borderRadius(10)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor(isSelected ? ImeTheme.TEXT_ON_ACCENT : ImeTheme.TEXT_PRIMARY)
      .backgroundColor(isSelected ? ImeTheme.ACCENT_BLUE : ImeTheme.BG_KEY)
      .onClick((): void => {
        onTap();
      })
  }
}

@Component
export struct EmojiPanelComponent {
  public onSelectEmoji: (emoji: string) => void = (): void => {};
  public onClose: () => void = (): void => {};

  build() {
    Column({ space: 6 }) {
      Grid() {
        ForEach(
          ImeConstants.COMMON_EMOJIS,
          (emoji: string) => {
            GridItem() {
              Text(emoji)
                .width('100%')
                .height(36)
                .textAlign(TextAlign.Center)
                .fontSize(22)
                .onClick((): void => {
                  this.onSelectEmoji(emoji);
                })
            }
          },
          (emoji: string): string => emoji
        )
      }
      .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr')
      .layoutWeight(1)
      .width('100%')

      Button($r('app.string.key_return'))
        .width('100%')
        .height(38)
        .fontSize(15)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .backgroundColor(ImeTheme.BG_ACTION_KEY)
        .onClick((): void => {
          this.onClose();
        })
    }
    .width('100%')
    .height(ImeConstants.NORMAL_DECK_HEIGHT_VP)
    .padding({ left: 8, right: 8, top: 4, bottom: 6 })
  }
}

@Component
export struct SymbolPanelComponent {
  public onSelectSymbol: (sym: string) => void = (): void => {};
  public onClose: () => void = (): void => {};

  build() {
    Column({ space: 6 }) {
      Grid() {
        ForEach(
          ImeConstants.COMMON_SYMBOLS,
          (sym: string) => {
            GridItem() {
              Text(sym)
                .width('100%')
                .height(34)
                .textAlign(TextAlign.Center)
                .fontSize(16)
                .fontColor(ImeTheme.TEXT_PRIMARY)
                .backgroundColor(ImeTheme.BG_KEY)
                .borderRadius(6)
                .onClick((): void => {
                  this.onSelectSymbol(sym);
                })
            }
          },
          (sym: string): string => sym
        )
      }
      .columnsTemplate('1fr 1fr 1fr 1fr 1fr 1fr 1fr 1fr')
      .columnsGap(4)
      .rowsGap(4)
      .layoutWeight(1)
      .width('100%')

      Button($r('app.string.key_return'))
        .width('100%')
        .height(38)
        .fontSize(15)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .backgroundColor(ImeTheme.BG_ACTION_KEY)
        .onClick((): void => {
          this.onClose();
        })
    }
    .width('100%')
    .height(ImeConstants.NORMAL_DECK_HEIGHT_VP)
    .padding({ left: 8, right: 8, top: 4, bottom: 6 })
  }
}

@Component
export struct VoicePanelComponent {
  @Prop isListening: boolean = false;
  @Prop statusKind: VoiceStatusKind = VoiceStatusKind.IDLE;
  @Prop transcript: string = '';
  public onToggleVoice: () => void = (): void => {};
  public onClose: () => void = (): void => {};

  build() {
    Column({ space: 8 }) {
      Column({ space: 10 }) {
        if (this.transcript.length > 0) {
          Text(this.transcript)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(ImeTheme.TEXT_PRIMARY)
            .maxLines(2)
            .textAlign(TextAlign.Center)
        } else {
          Text(this.resolveStatusResource())
            .fontSize(13)
            .fontColor(ImeTheme.TEXT_SECONDARY)
            .maxLines(2)
            .textAlign(TextAlign.Center)
        }

        Button(this.isListening ? $r('app.string.voice_stop_btn') : $r('app.string.voice_start_btn'))
          .height(40)
          .padding({ left: 24, right: 24 })
          .borderRadius(20)
          .fontSize(15)
          .fontColor(ImeTheme.TEXT_ON_ACCENT)
          .backgroundColor(this.isListening ? ImeTheme.ACCENT_RED : ImeTheme.ACCENT_BLUE)
          .onClick((): void => {
            this.onToggleVoice();
          })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)

      Button($r('app.string.key_return'))
        .width('100%')
        .height(38)
        .fontSize(15)
        .fontColor(ImeTheme.TEXT_PRIMARY)
        .backgroundColor(ImeTheme.BG_ACTION_KEY)
        .onClick((): void => {
          this.onClose();
        })
    }
    .width('100%')
    .height(ImeConstants.NORMAL_DECK_HEIGHT_VP)
    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
  }

  private resolveStatusResource(): Resource {
    if (this.statusKind === VoiceStatusKind.LISTENING) {
      return $r('app.string.voice_listening_hint');
    }
    if (this.statusKind === VoiceStatusKind.UNAVAILABLE) {
      return $r('app.string.voice_unavailable_hint');
    }
    return $r('app.string.voice_idle_hint');
  }
}
