import { hilog } from '@kit.PerformanceAnalysisKit';
import { ImeConstants } from '../constants/ImeConstants';

export class Logger {
  public static debug(message: string): void {
    hilog.debug(ImeConstants.LOG_DOMAIN, ImeConstants.LOG_TAG, '%{public}s', message);
  }

  public static info(message: string): void {
    hilog.info(ImeConstants.LOG_DOMAIN, ImeConstants.LOG_TAG, '%{public}s', message);
  }

  public static warn(message: string): void {
    hilog.warn(ImeConstants.LOG_DOMAIN, ImeConstants.LOG_TAG, '%{public}s', message);
  }

  public static error(message: string): void {
    hilog.error(ImeConstants.LOG_DOMAIN, ImeConstants.LOG_TAG, '%{public}s', message);
  }
}
