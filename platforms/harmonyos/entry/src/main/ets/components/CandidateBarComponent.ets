import { ImeConstants } from '../constants/ImeConstants';
import { ImeTheme } from '../constants/ImeTheme';
import { CandidateItemModel } from '../models/ImeModels';

@Component
export struct CandidateBarComponent {
  @Prop candidates: CandidateItemModel[] = [];
  @Prop highlightedIndex: number = 0;
  @Prop preeditText: string = '';
  @Prop hasPrevPage: boolean = false;
  @Prop hasNextPage: boolean = false;
  @Prop isDictReady: boolean = true;
  public onSelectCandidate: (indexInPage: number) => void = (): void => {};
  public onPageStep: (forward: boolean) => void = (): void => {};

  build() {
    Column() {
      if (this.preeditText.length > 0) {
        Text(this.preeditText)
          .fontSize(12)
          .fontColor(ImeTheme.TEXT_SECONDARY)
          .padding({ left: 10, right: 10, top: 2 })
          .width('100%')
          .textAlign(TextAlign.Start)
      }

      Row() {
        if (this.candidates.length === 0) {
          Text(this.isDictReady ? $r('app.string.empty_candidates_hint') : $r('app.string.dict_loading'))
            .fontSize(13)
            .fontColor(ImeTheme.TEXT_HINT)
            .padding({ left: 10 })
        } else {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(
                this.candidates,
                (item: CandidateItemModel) => {
                  Row({ space: 4 }) {
                    Text(`${item.index + 1}. ${item.text}`)
                      .fontSize(16)
                      .fontWeight(item.index === this.highlightedIndex ? FontWeight.Bold : FontWeight.Normal)
                      .fontColor(item.index === this.highlightedIndex ? ImeTheme.TEXT_ON_ACCENT : ImeTheme.TEXT_PRIMARY)
                    if (item.comment.length > 0) {
                      Text(item.comment)
                        .fontSize(11)
                        .fontColor(item.index === this.highlightedIndex ? ImeTheme.TEXT_ON_ACCENT : ImeTheme.TEXT_SECONDARY)
                    }
                  }
                  .backgroundColor(item.index === this.highlightedIndex ? ImeTheme.ACCENT_BLUE : ImeTheme.TRANSPARENT)
                  .borderRadius(6)
                  .padding({ left: 8, right: 8, top: 4, bottom: 4 })
                  .onClick((): void => {
                    this.onSelectCandidate(item.index);
                  })
                },
                (item: CandidateItemModel): string => `${item.index}_${item.text}`
              )
            }
            .padding({ left: 8, right: 8 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .layoutWeight(1)

          Row({ space: 4 }) {
            Button($r('app.string.page_prev'))
              .enabled(this.hasPrevPage)
              .fontSize(14)
              .height(28)
              .onClick((): void => {
                this.onPageStep(false);
              })
            Button($r('app.string.page_next'))
              .enabled(this.hasNextPage)
              .fontSize(14)
              .height(28)
              .onClick((): void => {
                this.onPageStep(true);
              })
          }
          .padding({ right: 8 })
        }
      }
      .height(ImeConstants.CANDIDATE_BAR_HEIGHT_VP)
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .backgroundColor(ImeTheme.BG_BAR)
  }
}
