import { InputMethodExtensionAbility, inputMethodEngine } from '@kit.IMEKit';
import { Want } from '@kit.AbilityKit';
import { display } from '@kit.ArkUI';
import { ImeConstants } from './constants/ImeConstants';
import { DictionaryRepository } from './repositories/DictionaryRepository';
import { EngineBridgeService } from './services/EngineBridgeService';
import { KeyboardControllerService } from './services/KeyboardControllerService';
import { Logger } from './utils/Logger';
import { KeyboardViewModel } from './viewmodels/KeyboardViewModel';

export default class ZhuoInputExtensionAbility extends InputMethodExtensionAbility {
  private readonly engineBridge: EngineBridgeService = new EngineBridgeService();
  private readonly controller: KeyboardControllerService = new KeyboardControllerService(this.engineBridge);
  private viewModel: KeyboardViewModel | undefined = undefined;
  private panel: inputMethodEngine.Panel | undefined = undefined;
  private isDestroyed: boolean = false;

  private readonly onInputStart = (
    kbController: inputMethodEngine.KeyboardController,
    client: inputMethodEngine.InputClient
  ): void => {
    this.controller.attachClient(client, kbController);
  };

  private readonly onInputStop = (): void => {
    this.controller.detachClient();
  };

  private readonly onKeyDown = (keyEvent: inputMethodEngine.KeyEvent): boolean => {
    const unicode: number = keyEvent.keyCode >= ImeConstants.KEYCODE_A
      && keyEvent.keyCode <= ImeConstants.KEYCODE_Z
      ? (97 + (keyEvent.keyCode - ImeConstants.KEYCODE_A))
      : 0;
    return this.controller.handleHardwareKey(
      ImeConstants.KEY_EVENT_DOWN,
      keyEvent.keyCode,
      unicode,
      0
    );
  };

  private readonly onKeyUp = (keyEvent: inputMethodEngine.KeyEvent): boolean => {
    return this.controller.handleHardwareKey(ImeConstants.KEY_EVENT_UP, keyEvent.keyCode, 0, 0);
  };

  public onCreate(want: Want): void {
    Logger.info(`ZhuoInput onCreate ability: ${want.abilityName ?? ''}`);
    this.isDestroyed = false;

    const viewModel: KeyboardViewModel = new KeyboardViewModel(this.controller);
    this.viewModel = viewModel;
    AppStorage.setOrCreate<KeyboardViewModel>(ImeConstants.STORAGE_KEY_VIEW_MODEL, viewModel);

    this.registerImeCallbacks();
    this.createKeyboardPanel();
    this.initDictionaryAsync(viewModel);
  }

  public onDestroy(): void {
    Logger.info('ZhuoInput onDestroy');
    this.isDestroyed = true;

    const ability: inputMethodEngine.InputMethodAbility = inputMethodEngine.getInputMethodAbility();
    ability.off('inputStart', this.onInputStart);
    ability.off('inputStop', this.onInputStop);

    const delegate: inputMethodEngine.KeyboardDelegate = inputMethodEngine.getKeyboardDelegate();
    delegate.off('keyDown', this.onKeyDown);
    delegate.off('keyUp', this.onKeyUp);

    this.viewModel?.destroy();
    this.viewModel = undefined;
    this.controller.detachClient();
    this.engineBridge.destroy();

    if (this.panel !== undefined) {
      ability.destroyPanel(this.panel).catch((err: Error): void => {
        Logger.error(`Failed to destroy panel: ${err.message}`);
      });
      this.panel = undefined;
    }
  }

  private initDictionaryAsync(viewModel: KeyboardViewModel): void {
    const userDir: string = this.context.filesDir;
    DictionaryRepository.prepareSystemDict(this.context)
      .then((dictPath: string): void => {
        if (this.isDestroyed) {
          return;
        }
        const ok: boolean = this.engineBridge.init(dictPath, userDir);
        viewModel.setDictReady(ok);
        if (ok) {
          DictionaryRepository.prepareHandwritingModel(this.context)
            .then((hwPath: string): void => {
              if (!this.isDestroyed) {
                this.engineBridge.loadHandwritingModel(hwPath);
              }
            })
            .catch((err: Error): void => {
              Logger.error(`Handwriting model init skipped: ${err.message}`);
            });
        }
      })
      .catch((err: Error): void => {
        Logger.error(`Async dictionary initialization failed: ${err.message}`);
      });
  }

  private registerImeCallbacks(): void {
    const ability: inputMethodEngine.InputMethodAbility = inputMethodEngine.getInputMethodAbility();
    ability.on('inputStart', this.onInputStart);
    ability.on('inputStop', this.onInputStop);

    const delegate: inputMethodEngine.KeyboardDelegate = inputMethodEngine.getKeyboardDelegate();
    delegate.on('keyDown', this.onKeyDown);
    delegate.on('keyUp', this.onKeyUp);
  }

  private createKeyboardPanel(): void {
    const ability: inputMethodEngine.InputMethodAbility = inputMethodEngine.getInputMethodAbility();
    const panelInfo: inputMethodEngine.PanelInfo = {
      type: inputMethodEngine.PanelType.SOFT_KEYBOARD,
      flag: inputMethodEngine.PanelFlag.FLG_FIXED
    };
    ability.createPanel(this.context, panelInfo).then((createdPanel: inputMethodEngine.Panel): void => {
      if (this.isDestroyed) {
        ability.destroyPanel(createdPanel).catch((err: Error): void => {
          Logger.error(`Failed to destroy stale panel: ${err.message}`);
        });
        return;
      }
      this.panel = createdPanel;
      const defaultDisplay: display.Display = display.getDefaultDisplaySync();
      const widthPx: number = defaultDisplay.width;
      const heightPx: number = Math.round(ImeConstants.DEFAULT_KEYBOARD_HEIGHT_VP * defaultDisplay.densityPixels);
      createdPanel.resize(widthPx, heightPx).catch((err: Error): void => {
        Logger.error(`Failed to resize panel: ${err.message}`);
      });
      createdPanel.setUiContent(ImeConstants.ROUTE_SOFT_KEYBOARD).catch((err: Error): void => {
        Logger.error(`Failed to setUiContent: ${err.message}`);
      });
    }).catch((err: Error): void => {
      Logger.error(`Failed to create keyboard panel: ${err.message}`);
    });
  }
}
