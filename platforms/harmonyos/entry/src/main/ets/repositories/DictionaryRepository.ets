import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { resourceManager } from '@kit.LocalizationKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { ImeConstants } from '../constants/ImeConstants';
import { Logger } from '../utils/Logger';

const DICT_META_FILENAME: string = 'system.zdict.meta';
const DICT_SCHEMA_VERSION: string = 'v1';
const CHUNK_BYTES: number = 256 * 1024;

export class DictionaryRepository {
  public static async prepareSystemDict(context: common.Context): Promise<string> {
    return DictionaryRepository.prepareRawAsset(context, ImeConstants.DICT_FILENAME, DICT_META_FILENAME);
  }

  public static async prepareHandwritingModel(context: common.Context): Promise<string> {
    return DictionaryRepository.prepareRawAsset(
      context,
      ImeConstants.HANDWRITING_FILENAME,
      'handwriting.zhand.meta'
    );
  }

  private static async prepareRawAsset(
    context: common.Context,
    filename: string,
    metaFilename: string
  ): Promise<string> {
    const filesDir: string = context.filesDir;
    const targetPath: string = `${filesDir}/${filename}`;
    const tmpPath: string = `${targetPath}.tmp`;
    const metaPath: string = `${filesDir}/${metaFilename}`;

    const mgr: resourceManager.ResourceManager = context.resourceManager;
    let rawFd: resourceManager.RawFileDescriptor | undefined = undefined;

    try {
      rawFd = await mgr.getRawFd(filename);
      const expectedMeta: string = `${rawFd.length}:${DICT_SCHEMA_VERSION}`;
      if (DictionaryRepository.isValidProvisioned(targetPath, metaPath, rawFd.length, expectedMeta)) {
        Logger.info(`Asset already provisioned (${filename}, ${rawFd.length} bytes)`);
        return targetPath;
      }

      DictionaryRepository.removeQuietly(tmpPath);
      const dstFile: fs.File = await fs.open(
        tmpPath,
        fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE
      );

      try {
        const buffer: ArrayBuffer = new ArrayBuffer(CHUNK_BYTES);
        let copied: number = 0;
        while (copied < rawFd.length) {
          const remaining: number = rawFd.length - copied;
          const batchSize: number = remaining < CHUNK_BYTES ? remaining : CHUNK_BYTES;
          const bytesRead: number = await fs.read(rawFd.fd, buffer, {
            offset: rawFd.offset + copied,
            length: batchSize
          });
          if (bytesRead <= 0) {
            break;
          }
          await fs.write(dstFile.fd, buffer, { length: bytesRead });
          copied += bytesRead;
        }
        await fs.fsync(dstFile.fd);
      } finally {
        await fs.close(dstFile);
      }

      await fs.rename(tmpPath, targetPath);
      DictionaryRepository.writeMeta(metaPath, expectedMeta);
      Logger.info(`Provisioned rawfile asset to ${targetPath} (${rawFd.length} bytes)`);
      return targetPath;
    } catch (err) {
      const bizErr: BusinessError = err as BusinessError;
      Logger.error(`Asset provisioning failed (${filename}, ${bizErr.code}): ${bizErr.message}`);
      DictionaryRepository.removeQuietly(tmpPath);
      throw new Error(`Failed to provision ${filename}: ${bizErr.message}`);
    } finally {
      if (rawFd !== undefined) {
        try {
          await mgr.closeRawFd(filename);
        } catch (closeErr) {
          const bizClose: BusinessError = closeErr as BusinessError;
          Logger.warn(`closeRawFd warning (${bizClose.code}): ${bizClose.message}`);
        }
      }
    }
  }

  private static isValidProvisioned(
    targetPath: string,
    metaPath: string,
    expectedSize: number,
    expectedMeta: string
  ): boolean {
    try {
      if (!fs.accessSync(targetPath) || !fs.accessSync(metaPath)) {
        return false;
      }
      const stat: fs.Stat = fs.statSync(targetPath);
      if (stat.size !== expectedSize) {
        return false;
      }
      const currentMeta: string = fs.readTextSync(metaPath).trim();
      return currentMeta === expectedMeta;
    } catch (_err) {
      return false;
    }
  }

  private static writeMeta(metaPath: string, metaContent: string): void {
    try {
      const metaFile: fs.File = fs.openSync(
        metaPath,
        fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.READ_WRITE
      );
      try {
        fs.writeSync(metaFile.fd, metaContent);
        fs.fsyncSync(metaFile.fd);
      } finally {
        fs.closeSync(metaFile);
      }
    } catch (err) {
      const bizErr: BusinessError = err as BusinessError;
      Logger.error(`Failed to write dictionary metadata (${bizErr.code}): ${bizErr.message}`);
      throw new Error(`Failed to write ${DICT_META_FILENAME}: ${bizErr.message}`);
    }
  }

  private static removeQuietly(path: string): void {
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (_err) {
      // Ignore cleanup failure for stale temporary dictionary artifacts
    }
  }
}
