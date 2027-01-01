package com.echoes9.echoscan;

import android.content.Context;

/** 统一扫描入口：优先 eSCL，失败或未实现 ScanJobs 时回退 WSD。 */
final class ScannerService {
    private ScannerService() {}

    static ScanModels.PendingScan scan(Context ctx, ScanModels.ScanDevice device,
                                       ScanModels.ScanOptions options, ScanModels.ProgressListener progress)
            throws ScanModels.ScanException {
        ScanModels.ScanException firstError = null;
        if (device.esclPort != null) {
            try {
                return new ESCLScanner(device.host, device.esclPort, device.esclTls).scan(ctx, options, progress);
            } catch (ScanModels.ScanException e) {
                firstError = e;
            }
        }
        if (device.wsdPort != null) {
            if (firstError != null) progress.onProgress("eSCL 不可用，改用 WSD 扫描…");
            try {
                return new WSDScanner(device).scan(ctx, options, progress);
            } catch (ScanModels.ScanException e) {
                if (firstError != null) {
                    throw new ScanModels.ScanException("eSCL：" + firstError.getMessage() + "；WSD：" + e.getMessage());
                }
                throw e;
            }
        }
        if (firstError != null) throw firstError;
        throw new ScanModels.ScanException("这台设备没有可用的扫描协议。");
    }
}
