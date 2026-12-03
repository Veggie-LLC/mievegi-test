"""見えベジ：売場の写真に映った人の「顔（頭）」にモザイクをかける（自社サーバー用の試作）

野菜が見えなくならないよう、隠すのは頭のまわりだけ。

流れ
  1. カメラが写真（JPEG）を受け取り用のフォルダに送ってくる（FTP など）
  2. 写真の中の「人」と、その目・鼻・耳の位置を探し、頭のまわりだけをモザイクにする
     （目や耳が見つからない人は、体の上の方＝頭がありそうな所を隠す）
  3. モザイク済みの写真だけを公開用のフォルダに「latest.jpg」として置く
  4. 元の写真はすぐに消す（モザイク前の写真を残さない）

安全のための決まり
  - 人を探す処理が失敗したら、その写真は公開しない（前の写真のまま）
  - 迷ったら隠す：見つける基準を低めにして、少しでも人らしければモザイク
  - 頭の範囲は大きめにとる（横顔やうつむいた顔も隠れるように）

使い方
  1枚だけ:      python3 mosaic.py 入力.jpg 出力.jpg
  フォルダ監視: python3 mosaic.py --watch 受け取りフォルダ 公開フォルダ
               （受け取りフォルダ/<カメラ名>/*.jpg → 公開フォルダ/<カメラ名>/latest.jpg）
"""
import os, sys, time, tempfile
import cv2
import numpy as np
from ultralytics import YOLO

PERSON = 0          # 「人」の番号
CONF = 0.10         # 人とみなす基準（低いほど慎重＝隠す方に倒す。物を人と間違えてもかまわない）

_model = None
def model():
    global _model
    if _model is None:
        _model = YOLO(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'yolov8s-pose.pt'))
    return _model


def find_people(img):
    """隠す範囲（頭のまわり）の一覧を返す。大きめの解像度で探して、遠くの小さな人も拾う。"""
    h, w = img.shape[:2]
    res = model().predict(img, imgsz=1280, conf=CONF, classes=[PERSON], verbose=False)[0]
    boxes = []
    kp = res.keypoints
    for k, (x1, y1, x2, y2) in enumerate(res.boxes.xyxy.cpu().numpy()):
        bw, bh = x2 - x1, y2 - y1
        pts = []
        if kp is not None and kp.data.shape[0] > k:
            for (px, py, c) in kp.data[k][:5].cpu().numpy():  # 鼻・両目・両耳
                if c > 0.3:
                    pts.append((px, py))
        if pts:
            xs, ys = [p[0] for p in pts], [p[1] for p in pts]
            cx, cy = (min(xs) + max(xs)) / 2, (min(ys) + max(ys)) / 2
            # 頭の大きさ：目・耳の広がりの約2.5倍、少なくとも体の幅の半分
            size = max((max(xs) - min(xs)) * 2.5, (max(ys) - min(ys)) * 2.5, bw * 0.5, 16)
            hx1, hy1, hx2, hy2 = cx - size / 2, cy - size * 0.6, cx + size / 2, cy + size * 0.55
        else:
            # 顔の目印が見えない（後ろ向き・小さい・一部だけ）→ 体の上の方を隠す
            hx1, hy1, hx2, hy2 = x1, y1, x2, y1 + max(bh * 0.25, bw * 0.6)
        boxes.append((max(0, int(hx1)), max(0, int(hy1)), min(w, int(hx2)), min(h, int(hy2))))
    return boxes


def pixelate(img, box):
    x1, y1, x2, y2 = box
    roi = img[y1:y2, x1:x2]
    if roi.size == 0:
        return
    # 1マスの大きさ：頭を約6マスに。小さく映った顔でも誰かわからない粗さにする
    cell = max(6, (y2 - y1) // 6)
    small = cv2.resize(roi, (max(1, roi.shape[1] // cell), max(1, roi.shape[0] // cell)), interpolation=cv2.INTER_LINEAR)
    img[y1:y2, x1:x2] = cv2.resize(small, (roi.shape[1], roi.shape[0]), interpolation=cv2.INTER_NEAREST)


def process(src, dst):
    """1枚処理する。成功したら (True, 人数)。失敗したら公開せず (False, 理由)。"""
    img = cv2.imread(src)
    if img is None:
        return False, '写真が読めない'
    try:
        boxes = find_people(img)
    except Exception as e:  # 人を探せなかった写真は公開しない
        return False, f'人を探す処理に失敗: {e}'
    for b in boxes:
        pixelate(img, b)
    # 書きかけの写真が公開されないよう、別名で書いてから入れ替える
    fd, tmp = tempfile.mkstemp(suffix='.jpg', dir=os.path.dirname(os.path.abspath(dst)))
    os.close(fd)
    ok = cv2.imwrite(tmp, img, [cv2.IMWRITE_JPEG_QUALITY, 85])
    if not ok:
        os.remove(tmp)
        return False, '保存に失敗'
    os.replace(tmp, dst)
    return True, len(boxes)


def watch(inbox, public, every=2.0):
    print(f'見張り開始: {inbox} → {public}')
    while True:
        for cam in sorted(os.listdir(inbox)):
            d = os.path.join(inbox, cam)
            if not os.path.isdir(d):
                continue
            files = sorted(f for f in os.listdir(d) if f.lower().endswith(('.jpg', '.jpeg')))
            for f in files:
                src = os.path.join(d, f)
                if time.time() - os.path.getmtime(src) < 2:  # まだ送られている途中かもしれない
                    continue
                os.makedirs(os.path.join(public, cam), exist_ok=True)
                newest = f == files[-1]
                if newest:
                    ok, info = process(src, os.path.join(public, cam, 'latest.jpg'))
                    print(time.strftime('%H:%M:%S'), cam, f, '公開' if ok else '公開せず', info, flush=True)
                os.remove(src)  # 元の写真は、成功しても失敗しても残さない
        time.sleep(every)


if __name__ == '__main__':
    if len(sys.argv) == 4 and sys.argv[1] == '--watch':
        watch(sys.argv[2], sys.argv[3])
    elif len(sys.argv) == 3:
        print(process(sys.argv[1], sys.argv[2]))
    else:
        print(__doc__)
