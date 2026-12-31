#!/usr/bin/env python3
"""HP LaserJet Pro MFP M128fn 无驱动扫描工具（macOS，纯标准库）。

原理：该机型没有可用的 AirScan/eSCL 任务接口，但开放了 WSD Scan 服务
(TCP 3911, /scanner)。本脚本直接走 WSD 协议提交任务、取回 BMP 图像，
再用系统自带的 sips 转成 PDF / JPEG / PNG，不需要安装 HP 驱动或任何依赖。

用法示例：
    python3 hp_scan.py                          # 平板，A4，300dpi 灰度，输出 PDF
    python3 hp_scan.py --source adf             # 自动进稿器，多页合成一个 PDF
    python3 hp_scan.py --dpi 600 --color color  # 600dpi 彩色
    python3 hp_scan.py --paper letter           # 纸张尺寸：a4/a5/b5/letter/legal/photo4x6
    python3 hp_scan.py --format jpg --output ~/Desktop/scan.jpg
    python3 hp_scan.py --host 192.168.1.31      # 指定 IP
"""

from __future__ import annotations

import argparse
import datetime as _dt
import os
import re
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import uuid

WSA_NS = "http://schemas.xmlsoap.org/ws/2004/08/addressing"
WSD_NS = "http://schemas.microsoft.com/windows/2006/08/wdp/scan"
ACTION_PREFIX = "http://schemas.microsoft.com/windows/2006/08/wdp/scan/"
OWNER_PREFIX = "hp-mac-scan"

# 打印机通过 WSD 支持的分辨率；不在列表里的值会被固件静默降成 75dpi
WSD_RESOLUTIONS = (75, 150, 300, 600, 1200)
WSD_BUSY_DEADLINE = 30.0
WSD_CREATE_TIMEOUT = 60.0
WSD_ADMIN_TIMEOUT = 5.0

# 可选纸张尺寸（毫米）：id -> (显示名, 宽 mm, 高 mm)
# 实际下发给 WSD 的 InputMediaSize / ScanRegion 单位为 1/1000 英寸，见 paper_media()
PAPER_SIZES = {
    "a4": ("A4", 210.0, 297.0),
    "a5": ("A5", 148.0, 210.0),
    "b5": ("B5 (JIS)", 182.0, 257.0),
    "letter": ("Letter", 215.9, 279.4),
    "legal": ("Legal", 215.9, 355.6),
    "photo4x6": ("6寸照片", 102.0, 152.0),
}
# 超出平板玻璃范围的纸张（只能用自动进稿器）
ADF_ONLY_PAPERS = {"legal"}


def paper_media(paper: str) -> tuple[int, int]:
    """纸张毫米尺寸 -> WSD 介质尺寸（1/1000 英寸）。"""
    _, w_mm, h_mm = PAPER_SIZES[paper]
    return round(w_mm / 25.4 * 1000.0), round(h_mm / 25.4 * 1000.0)


COLOR_WSD = {"color": "RGB24", "gray": "Grayscale8", "lineart": "BlackAndWhite1"}


# --------------------------------------------------------------------------- #
# 基础工具
# --------------------------------------------------------------------------- #
def _text(xml: str, tag: str) -> str | None:
    m = re.search(rf"<(?:\w+:)?{tag}(?:\s[^>]*)?>([^<]*)</(?:\w+:)?{tag}>", xml)
    return m.group(1).strip() if m else None


def _machine_id() -> str:
    """主机名 FNV-1a 哈希，避免把主机名直接发给打印机。"""
    name = socket.gethostname()
    h = 0x811C9DC5
    for b in name.encode("utf-8", "ignore"):
        h = ((h ^ b) * 0x01000193) & 0xFFFFFFFF
    return f"{h:08x}"


def _job_owner() -> str:
    return f"{OWNER_PREFIX}/{_machine_id()}/{os.getpid()}"


def _pid_alive(pid: int) -> bool:
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def _resolve(host: str) -> str:
    try:
        return socket.gethostbyname(host)
    except OSError as exc:
        raise SystemExit(
            f"无法解析打印机地址 {host!r}：{exc}\n"
            "请确认与打印机在同一局域网，或用 --host 指定 IP（可在打印机面板查看）。"
        )


def _snap_dpi(dpi: int) -> int:
    for r in WSD_RESOLUTIONS:
        if r >= dpi:
            return r
    return WSD_RESOLUTIONS[-1]


# --------------------------------------------------------------------------- #
# WSD SOAP 通信
# --------------------------------------------------------------------------- #
def _envelope(url: str, action: str, body: str) -> bytes:
    msg = (
        '<?xml version="1.0" encoding="UTF-8"?>\n'
        '<s:Envelope xmlns:s="http://www.w3.org/2003/05/soap-envelope" '
        f'xmlns:a="{WSA_NS}" xmlns:sca="{WSD_NS}">\n'
        "<s:Header>\n"
        f'<a:Action s:mustUnderstand="1">{action}</a:Action>\n'
        f"<a:MessageID>urn:uuid:{uuid.uuid4()}</a:MessageID>\n"
        f'<a:To s:mustUnderstand="1">{url}</a:To>\n'
        "<a:ReplyTo><a:Address>http://schemas.xmlsoap.org/ws/2004/08/addressing/"
        "role/anonymous</a:Address></a:ReplyTo>\n"
        "</s:Header>\n"
        f"<s:Body>{body}</s:Body>\n"
        "</s:Envelope>"
    )
    return msg.encode("utf-8")


def wsd_post(url: str, action: str, body: str, timeout: float) -> tuple[int, bytes]:
    """POST 到 WSD 服务，返回 (HTTP 状态码, 响应体)。4xx/5xx 也返回响应体。"""
    full_action = ACTION_PREFIX + action
    req = urllib.request.Request(
        url,
        data=_envelope(url, full_action, body),
        headers={
            "Content-Type": f'application/soap+xml; charset=utf-8; action="{full_action}"',
            "User-Agent": "WSDAPI",
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return resp.status, resp.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


def _fault_text(body: bytes) -> str:
    txt = body.decode("utf-8", "ignore")
    reason = _text(txt, "Text") or _text(txt, "faultstring") or ""
    code = _text(txt, "Value") or ""
    return (code + " " + reason).strip() or txt[:300]


# --------------------------------------------------------------------------- #
# 活动任务管理：清掉遗留任务，避免扫描仪被占住
# --------------------------------------------------------------------------- #
def _parse_active_jobs(xml: str) -> list[dict]:
    jobs = []
    chunks = re.findall(r"<(?:\w+:)?JobSummary>.*?</(?:\w+:)?JobSummary>", xml, re.S)
    if not chunks:
        chunks = [c for c in xml.split("JobSummary>") if "JobId>" in c]
    for chunk in chunks:
        jid = _text(chunk, "JobId")
        if not jid:
            continue
        owner = _text(chunk, "JobOriginatingUserName") or _text(chunk, "JobName") or ""
        jobs.append({"id": jid, "owner": owner, "state": _text(chunk, "JobState") or ""})
    return jobs


def _is_abandoned_by_us(owner: str) -> bool:
    if owner == OWNER_PREFIX:
        return True
    parts = owner.split("/")
    if len(parts) < 3 or parts[0] != OWNER_PREFIX:
        return False
    if parts[1] != _machine_id():
        return False
    try:
        pid = int(parts[2])
    except ValueError:
        return False
    return pid == os.getpid() or not _pid_alive(pid)


def _cancel_job(url: str, job_id: str) -> None:
    try:
        wsd_post(
            url,
            "CancelJob",
            f"<sca:CancelJobRequest><sca:JobId>{job_id}</sca:JobId></sca:CancelJobRequest>",
            WSD_ADMIN_TIMEOUT,
        )
    except Exception:
        pass


def _active_jobs(url: str) -> list[dict] | None:
    """返回活动任务列表；服务无响应返回 None。"""
    for _ in range(2):
        try:
            status, body = wsd_post(
                url,
                "GetActiveJobs",
                "<sca:GetActiveJobsRequest/>",
                WSD_ADMIN_TIMEOUT,
            )
        except (OSError, socket.timeout):
            continue
        if status == 200:
            return _parse_active_jobs(body.decode("utf-8", "ignore"))
        return []
    return None


def _wait_until_free(url: str) -> None:
    """清理本工具遗留任务；等待其他电脑/程序的任务结束（最多 30 秒）。"""
    deadline = time.monotonic() + WSD_BUSY_DEADLINE
    while True:
        jobs = _active_jobs(url)
        if jobs is None:
            raise SystemExit(
                "打印机 WSD 扫描服务没有响应（TCP 3911）。\n"
                "请确认打印机在线；若刚唤醒，等几秒后重试。"
            )
        foreign = []
        for job in jobs:
            if _is_abandoned_by_us(job["owner"]):
                _cancel_job(url, job["id"])
            else:
                foreign.append(job)
        if not foreign:
            return
        if time.monotonic() >= deadline:
            raise SystemExit(
                f"扫描仪正被其他任务占用（任务号 {foreign[0]['id']}），请稍后重试。"
            )
        time.sleep(2.0)


# --------------------------------------------------------------------------- #
# 创建任务 / 取图
# --------------------------------------------------------------------------- #
def create_scan_job(
    url: str,
    source: str,
    color: str,
    dpi: int,
    region: tuple[int, int, int, int],
    media: tuple[int, int],
) -> tuple[str, str]:
    media_w, media_h = media
    images = 1 if source == "platen" else 0  # 0 = ADF 全部页
    owner = _job_owner()
    rx, ry, rw, rh = region
    body = (
        "<sca:CreateScanJobRequest><sca:ScanTicket>\n"
        "<sca:JobDescription>"
        f"<sca:JobName>{owner}</sca:JobName>"
        f"<sca:JobOriginatingUserName>{owner}</sca:JobOriginatingUserName>"
        "<sca:JobInformation>hp-mac-scan</sca:JobInformation>"
        "</sca:JobDescription>\n"
        "<sca:DocumentParameters>"
        "<sca:Format>dib</sca:Format>"
        f"<sca:ImagesToTransfer>{images}</sca:ImagesToTransfer>"
        "<sca:ContentType>Photo</sca:ContentType>"
        f"<sca:InputSize><sca:InputMediaSize><sca:Width>{media_w}</sca:Width>"
        f"<sca:Height>{media_h}</sca:Height></sca:InputMediaSize></sca:InputSize>"
        f"<sca:InputSource>{'Platen' if source == 'platen' else 'ADF'}</sca:InputSource>"
        "<sca:MediaSides><sca:MediaFront>"
        f"<sca:ColorProcessing>{COLOR_WSD[color]}</sca:ColorProcessing>"
        f"<sca:Resolution><sca:Width>{dpi}</sca:Width><sca:Height>{dpi}</sca:Height></sca:Resolution>"
        "<sca:ScanRegion>"
        f"<sca:ScanRegionXOffset>{rx}</sca:ScanRegionXOffset>"
        f"<sca:ScanRegionYOffset>{ry}</sca:ScanRegionYOffset>"
        f"<sca:ScanRegionWidth>{rw}</sca:ScanRegionWidth>"
        f"<sca:ScanRegionHeight>{rh}</sca:ScanRegionHeight>"
        "</sca:ScanRegion>"
        "</sca:MediaFront></sca:MediaSides>"
        "</sca:DocumentParameters>\n"
        "</sca:ScanTicket></sca:CreateScanJobRequest>"
    )
    deadline = time.monotonic() + WSD_BUSY_DEADLINE
    while True:
        status, resp = wsd_post(url, "CreateScanJob", body, WSD_CREATE_TIMEOUT)
        txt = resp.decode("utf-8", "ignore")
        if status == 200:
            job_id, token = _text(txt, "JobId"), _text(txt, "JobToken")
            if job_id and token:
                return job_id, token
            raise SystemExit(f"打印机返回了无法识别的任务响应：{txt[:300]}")
        fault = _fault_text(resp)
        if status >= 500 and "NotAcceptingJobs" in fault and time.monotonic() < deadline:
            time.sleep(2.0)
            continue
        raise SystemExit(f"创建扫描任务失败（HTTP {status}）：{fault}")


def retrieve_image(url: str, job_id: str, token: str, timeout: float) -> tuple[int, bytes]:
    body = (
        "<sca:RetrieveImageRequest>"
        "<sca:DocumentDescription><sca:DocumentName>IMAGE000.BMP</sca:DocumentName></sca:DocumentDescription>"
        f"<sca:JobId>{job_id}</sca:JobId>"
        f"<sca:JobToken>{token}</sca:JobToken>"
        "</sca:RetrieveImageRequest>"
    )
    return wsd_post(url, "RetrieveImage", body, timeout)


# --------------------------------------------------------------------------- #
# 图像提取与格式转换
# --------------------------------------------------------------------------- #
def _bmp_offset(data: bytes) -> int | None:
    """合法的 BMP 返回截断长度，否则 None。"""
    if len(data) < 54 or data[:2] != b"BM":
        return None
    hdr_size = int.from_bytes(data[14:18], "little")
    off_bits = int.from_bytes(data[10:14], "little")
    if hdr_size not in (40, 52, 56, 108, 124) or not (54 <= off_bits < len(data)):
        return None
    size = int.from_bytes(data[2:6], "little")
    return size if 54 <= size <= len(data) else len(data)


def _dib_to_bmp(dib: bytes) -> bytes | None:
    if len(dib) < 40:
        return None
    hdr_size = int.from_bytes(dib[0:4], "little")
    if hdr_size not in (40, 52, 56, 108, 124):
        return None
    bpp = int.from_bytes(dib[14:16], "little")
    clr_used = int.from_bytes(dib[32:36], "little")
    palette = (clr_used or (1 << bpp)) * 4 if bpp <= 8 else 0
    off_bits = 14 + hdr_size + palette
    size = 14 + len(dib)
    header = b"BM" + size.to_bytes(4, "little") + b"\x00\x00\x00\x00" + off_bits.to_bytes(4, "little")
    return header + dib


def extract_image(body: bytes) -> bytes:
    """从 WSD RetrieveImage 响应（MTOM/XOP 或裸数据）中取出 BMP/JPEG。"""
    if body.startswith(b"%PDF") or body.startswith(b"\xff\xd8"):
        return body
    for ctype in (b"image/bmp", b"image/dib", b"image/jpeg"):
        pos = body.find(ctype)
        while pos != -1:
            hdr_end = body.find(b"\r\n\r\n", pos)
            if hdr_end == -1:
                break
            start = hdr_end + 4
            end = body.find(b"\r\n--", start)
            part = body[start:end if end != -1 else len(body)]
            if ctype == b"image/jpeg":
                if part.startswith(b"\xff\xd8"):
                    return part
            else:
                if part.startswith(b"BM"):
                    n = _bmp_offset(part)
                    if n:
                        return part[:n]
                wrapped = _dib_to_bmp(part)
                if wrapped:
                    return wrapped
            pos = body.find(ctype, pos + 1)
    # 兜底：从正文里找带合法文件头的 BMP
    pos = body.find(b"BM")
    while pos != -1:
        n = _bmp_offset(body[pos:])
        if n:
            return body[pos:pos + n]
        pos = body.find(b"BM", pos + 1)
    raise SystemExit("打印机返回的数据里没有图像内容。")


# --------------------------------------------------------------------------- #
# 全黑页检测（设备未就绪/首帧异常时偶尔返回全黑页，直接跳过）
# --------------------------------------------------------------------------- #
BLACK_PIXEL_MAX = 16       # 单像素灰度 ≤16 记为“黑像素”
BLACK_PIXEL_CEIL = 24      # 整页最亮采样像素也必须 ≤24
BLACK_RATIO = 0.99         # 黑像素占比阈值（≥99%）
BLACK_SAMPLE_SIDE = 128    # 每个方向最多采样 128 个点（约 1.6 万像素），足够判断且耗时可控


def _bmp_layout(data: bytes) -> tuple[int, int, int, int, int, int] | None:
    """解析 BMP 头，返回 (宽, 高, bpp, 像素偏移, 调色板偏移, 调色板项数)；不认识的格式返回 None。"""
    if len(data) < 54 or data[:2] != b"BM":
        return None
    off_bits = int.from_bytes(data[10:14], "little")
    hdr_size = int.from_bytes(data[14:18], "little")
    if hdr_size < 40 or 14 + hdr_size > len(data):
        return None
    width = int.from_bytes(data[18:22], "little", signed=True)
    height = abs(int.from_bytes(data[22:26], "little", signed=True))
    bpp = int.from_bytes(data[28:30], "little")
    compression = int.from_bytes(data[30:34], "little")
    if width <= 0 or height <= 0 or bpp not in (1, 4, 8, 24, 32):
        return None
    if compression != 0:       # 只认识 BI_RGB；压缩/位域格式保守不判
        return None
    clr_used = int.from_bytes(data[46:50], "little")
    palette_off = 14 + hdr_size
    entries = 0 if bpp > 8 else (clr_used or (1 << bpp))
    return width, height, bpp, off_bits, palette_off, entries


def is_all_black_bmp(data: bytes) -> bool:
    """判断一页 BMP 是否为全黑页：≥99% 采样像素灰度 ≤16 且最亮采样像素 ≤24。

    按 bpp 分别采样：1bpp 按位取 0/1 后查调色板（已映射为 0/255）、8bpp 查调色板数据、
    24/32bpp 取通道求亮度。无法解析或数据不完整时返回 False（保守：绝不因为看不懂而丢页）。
    """
    layout = _bmp_layout(data)
    if layout is None:
        return False
    width, height, bpp, off_bits, palette_off, entries = layout
    row_bytes = ((width * bpp + 31) // 32) * 4
    if off_bits < 54 or off_bits + row_bytes * height > len(data):
        return False

    palette_luma: list[int] = []
    if bpp <= 8:
        if palette_off + entries * 4 > len(data):
            return False
        for i in range(entries):
            base = palette_off + i * 4
            b, g, r = data[base], data[base + 1], data[base + 2]
            palette_luma.append((r * 299 + g * 587 + b * 114) // 1000)

    row_step = max(1, height // BLACK_SAMPLE_SIDE)
    col_step = max(1, width // BLACK_SAMPLE_SIDE)
    total = 0
    dark = 0
    for y in range(0, height, row_step):
        row_start = off_bits + y * row_bytes
        for x in range(0, width, col_step):
            if bpp >= 24:
                p = row_start + x * (bpp // 8)
                b, g, r = data[p], data[p + 1], data[p + 2]
                value = (r * 299 + g * 587 + b * 114) // 1000
            elif bpp == 8:
                idx = data[row_start + x]
                value = palette_luma[idx] if idx < len(palette_luma) else 255
            elif bpp == 4:
                byte = data[row_start + x // 2]
                idx = (byte >> 4) if (x % 2 == 0) else (byte & 0x0F)
                value = palette_luma[idx] if idx < len(palette_luma) else 255
            else:  # 1bpp：按位取 0/1，黑白图调色板已映射成 0/255
                byte = data[row_start + x // 8]
                idx = (byte >> (7 - (x % 8))) & 1
                value = palette_luma[idx] if idx < len(palette_luma) else 255
            if value > BLACK_PIXEL_CEIL:
                return False     # 只要有一个明显亮的采样点就不是全黑页
            total += 1
            if value <= BLACK_PIXEL_MAX:
                dark += 1
    if total == 0:
        return False
    return dark / total >= BLACK_RATIO


def _run(cmd: list[str]) -> None:
    proc = subprocess.run(cmd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise SystemExit(f"图像转换失败：{' '.join(cmd)}\n{proc.stderr.strip()}")


def _sips(src: str, dst: str, fmt: str, extra: list[str] | None = None) -> None:
    cmd = ["sips", "-s", "format", fmt] + (extra or []) + [src, "--out", dst]
    _run(cmd)


def _rotate180_args(rotate: bool) -> list[str]:
    """进稿器（ADF）进纸路径的固件输出方向与平板相反，需旋转 180° 矫正。"""
    return ["-r", "180"] if rotate else []


def _jpeg_size(data: bytes) -> tuple[int, int]:
    i = 2
    while i < len(data) - 9:
        if data[i] != 0xFF:
            i += 1
            continue
        marker = data[i + 1]
        if marker in (0xD8, 0x01) or 0xD0 <= marker <= 0xD7:
            i += 2
            continue
        seg_len = int.from_bytes(data[i + 2:i + 4], "big")
        if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
            h = int.from_bytes(data[i + 5:i + 7], "big")
            w = int.from_bytes(data[i + 7:i + 9], "big")
            return w, h
        i += 2 + seg_len
    raise SystemExit("无法读取 JPEG 尺寸。")


def build_pdf(jpegs: list[bytes], dpi: int) -> bytes:
    """把若干 JPEG 页拼成一个多页 PDF（无需第三方库）。"""
    n = len(jpegs)
    objects: list[bytes] = []  # 按对象号顺序：1=Catalog, 2=Pages, 之后每页 3 个对象

    def add(obj: bytes) -> int:
        objects.append(obj)
        return len(objects)

    add(b"")  # 占位 1 Catalog
    add(b"")  # 占位 2 Pages
    page_ids = []
    for jpeg in jpegs:
        w_px, h_px = _jpeg_size(jpeg)
        w_pt, h_pt = w_px * 72.0 / dpi, h_px * 72.0 / dpi
        content = f"q {w_pt:.2f} 0 0 {h_pt:.2f} 0 0 cm /Im0 Do Q\n".encode()
        content_id = add(b"<< /Length %d >>\nstream\n" % len(content) + content + b"endstream")
        image_id = add(
            b"<< /Type /XObject /Subtype /Image /Width %d /Height %d /ColorSpace /DeviceRGB "
            b"/BitsPerComponent 8 /Filter /DCTDecode /Length %d >>\nstream\n" % (w_px, h_px, len(jpeg))
            + jpeg + b"\nendstream"
        )
        page_id = add(
            f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {w_pt:.2f} {h_pt:.2f}] "
            f"/Resources << /XObject << /Im0 {image_id} 0 R >> >> "
            f"/Contents {content_id} 0 R >>".encode()
        )
        page_ids.append(page_id)
    objects[0] = b"<< /Type /Catalog /Pages 2 0 R >>"
    kids = " ".join(f"{pid} 0 R" for pid in page_ids)
    objects[1] = f"<< /Type /Pages /Kids [{kids}] /Count {n} >>".encode()

    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = [0]
    for idx, obj in enumerate(objects, start=1):
        offsets.append(len(out))
        out += f"{idx} 0 obj\n".encode() + obj + b"\nendobj\n"
    xref_pos = len(out)
    out += f"xref\n0 {len(objects) + 1}\n".encode()
    out += b"0000000000 65535 f \n"
    for off in offsets[1:]:
        out += f"{off:010d} 00000 n \n".encode()
    out += (
        f"trailer\n<< /Size {len(objects) + 1} /Root 1 0 R >>\nstartxref\n{xref_pos}\n%%EOF\n"
    ).encode()
    return bytes(out)


# --------------------------------------------------------------------------- #
# 主流程
# --------------------------------------------------------------------------- #
def adf_state(ip: str) -> str | None:
    try:
        with urllib.request.urlopen(f"http://{ip}/eSCL/ScannerStatus", timeout=3) as resp:
            xml = resp.read().decode("utf-8", "ignore")
    except Exception:
        return None
    return _text(xml, "AdfState")


def parse_region(raw: str | None, media: tuple[int, int]) -> tuple[int, int, int, int]:
    if not raw:
        return (0, 0, media[0], media[1])
    try:
        x, y, w, h = (int(v) for v in raw.split(","))
    except ValueError:
        raise SystemExit("--region 格式应为 x,y,width,height（单位 1/1000 英寸）")
    if min(x, y) < 0 or w <= 0 or h <= 0:
        raise SystemExit("--region 数值不合法")
    return x, y, w, h


def main() -> int:
    ap = argparse.ArgumentParser(
        description="HP LaserJet Pro MFP M128fn 无驱动扫描（WSD Scan，macOS 自带 sips 转换）",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument("--host", default=os.environ.get("HP_SCAN_HOST", "YW-3.local"),
                    help="打印机主机名或 IP（默认 YW-3.local）")
    ap.add_argument("--source", choices=("platen", "adf"), default="platen",
                    help="platen=平板玻璃，adf=自动进稿器（可多页）；默认 platen")
    ap.add_argument("--color", choices=("gray", "color", "lineart"), default="gray",
                    help="灰度/彩色/黑白二值；默认 gray")
    ap.add_argument("--dpi", type=int, default=300,
                    help="75/150/300/600/1200；默认 300（其他值会向上取到支持档位）")
    ap.add_argument("--format", choices=("pdf", "jpg", "png"), default="pdf",
                    help="输出格式；默认 pdf")
    ap.add_argument("--paper", choices=tuple(PAPER_SIZES), default="a4",
                    help="纸张尺寸；默认 a4（legal 超出平板玻璃范围，仅可用于 --source adf）")
    ap.add_argument("--output", help="输出文件路径；默认 ~/Documents/scan-时间戳.扩展名")
    ap.add_argument("--region", help="扫描区域 x,y,width,height（单位 1/1000 英寸）")
    ap.add_argument("--adf-check", action="store_true",
                    help="提交前用 eSCL 状态预检 ADF 纸量（本机固件上报不可靠，默认关闭）")
    args = ap.parse_args()

    if args.dpi <= 0 or args.dpi > 1200:
        ap.error("--dpi 需在 1-1200 之间")
    dpi = _snap_dpi(args.dpi)
    if dpi != args.dpi:
        print(f"[i] 打印机支持 {WSD_RESOLUTIONS}，分辨率按 {dpi}dpi 执行。", file=sys.stderr)

    # 先校验纸张/区域（纯本地检查），再解析主机地址：
    # 否则主机名解析失败会掩盖“Legal 不能用在平板”这类参数错误
    media_w, media_h = paper_media(args.paper)
    if args.source == "platen" and args.paper in ADF_ONLY_PAPERS:
        raise SystemExit(
            f"{PAPER_SIZES[args.paper][0]} 超出平板玻璃范围（最大 A4），请改用 --source adf。"
        )
    region = parse_region(args.region, (media_w, media_h))
    if region[0] + region[2] > media_w or region[1] + region[3] > media_h:
        raise SystemExit("扫描区域超出了纸张范围。")

    # 预检 ADF 纸量也要用到 ip，放在参数校验之后、创建任务之前
    ip = _resolve(args.host)
    url = f"http://{ip}:3911/scanner"

    if args.source == "adf" and args.adf_check:
        state = adf_state(ip)
        if state and "Empty" in state:
            raise SystemExit("自动进稿器里没有检测到纸张，请放纸后重试。")

    if args.output:
        out_path = os.path.abspath(os.path.expanduser(args.output))
    else:
        ext = "jpg" if args.format == "jpg" else args.format
        stamp = _dt.datetime.now().strftime("%Y%m%d-%H%M%S")
        out_path = os.path.expanduser(f"~/Documents/scan-{stamp}.{ext}")
    if args.format == "jpg" and not out_path.lower().endswith((".jpg", ".jpeg")):
        out_path += ".jpg"
    os.makedirs(os.path.dirname(out_path), exist_ok=True)

    started = time.time()
    paper_name = PAPER_SIZES[args.paper][0]
    print(
        f"[i] {ip}  {args.source}  {paper_name}  {args.color}  {dpi}dpi  ->  {args.format}",
        file=sys.stderr,
    )

    _wait_until_free(url)

    job_id, token = create_scan_job(
        url, args.source, args.color, dpi, region, (media_w, media_h)
    )
    print(f"[i] 任务已创建（#{job_id}），等待扫描…", file=sys.stderr)

    retrieve_timeout = 60.0 if dpi <= 300 else (180.0 if dpi <= 600 else 400.0)
    pages: list[bytes] = []
    retrieved = 0      # 取到的页数（含被跳过的全黑页）
    skipped_black = 0
    try:
        time.sleep(0.2)
        while True:
            try:
                status, body = retrieve_image(url, job_id, token, retrieve_timeout)
            except (socket.timeout, TimeoutError, urllib.error.URLError) as exc:
                if retrieved:
                    break  # ADF 取完最后一页后可能直接超时，视为结束
                raise SystemExit(f"取回扫描图像超时：{exc}")
            if status == 200:
                retrieved += 1
                page = extract_image(body)
                if is_all_black_bmp(page):
                    skipped_black += 1
                    print(f"[i] 已跳过 {skipped_black} 页全黑页", file=sys.stderr)
                else:
                    pages.append(page)
                if args.source == "platen" or retrieved >= 99:
                    break
                continue
            fault = _fault_text(body)
            # 关键：ADF 已取到页后，任何非 200 响应都视为“没有更多页”正常结束
            # （不同固件的结束文案不一致，如 JobCompletedSuccessfully / NoMoreImages，
            #  不能因为文案不匹配就把已取到的页全部丢弃，与 Swift 侧行为保持一致）。
            if retrieved:
                break
            raise SystemExit(
                "自动进稿器没有取到图像（可能缺纸或卡纸）。" if args.source == "adf"
                else f"取回扫描图像失败（HTTP {status}）：{fault}"
            )
    finally:
        _cancel_job(url, job_id)

    if not pages:
        if skipped_black:
            raise SystemExit("扫描仪返回的页面全黑（可能未就绪），请稍后重试。")
        raise SystemExit("没有取到任何扫描页。")

    with tempfile.TemporaryDirectory(prefix="hp-scan-") as tmp:
        bmp_paths = []
        for idx, data in enumerate(pages):
            p = os.path.join(tmp, f"page-{idx}.bmp")
            with open(p, "wb") as fh:
                fh.write(data)
            bmp_paths.append(p)

        # 进稿器扫描的每一页整体旋转 180°（平板路径保持不变）
        rotate = _rotate180_args(args.source == "adf")

        if args.format == "png":
            targets = [out_path] if len(pages) == 1 else [
                re.sub(r"\.png$", f"-{i + 1}.png", out_path, flags=re.I) for i in range(len(pages))
            ]
            for src, dst in zip(bmp_paths, targets):
                _sips(src, dst, "png", rotate)
            outputs = targets
        else:
            jpegs = []
            for idx, src in enumerate(bmp_paths):
                jp = os.path.join(tmp, f"page-{idx}.jpg")
                _sips(src, jp, "jpeg", rotate + ["-s", "formatOptions", "90"])
                with open(jp, "rb") as fh:
                    jpegs.append(fh.read())
            if args.format == "pdf":
                with open(out_path, "wb") as fh:
                    fh.write(build_pdf(jpegs, dpi))
                outputs = [out_path]
            else:
                targets = [out_path] if len(pages) == 1 else [
                    re.sub(r"\.jpe?g$", f"-{i + 1}.jpg", out_path, flags=re.I) for i in range(len(pages))
                ]
                for data, dst in zip(jpegs, targets):
                    with open(dst, "wb") as fh:
                        fh.write(data)
                outputs = targets

    elapsed = time.time() - started
    skipped_note = f"（已跳过 {skipped_black} 页全黑页）" if skipped_black else ""
    print(f"[ok] 共 {len(pages)} 页{skipped_note}，用时 {elapsed:.1f} 秒")
    for p in outputs:
        print(p)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        print("\n已取消。", file=sys.stderr)
        sys.exit(130)
    except BrokenPipeError:
        sys.exit(0)
