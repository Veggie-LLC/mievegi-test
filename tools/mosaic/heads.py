"""上から撮った売場写真で「人の頭」を探す（OpenCVだけで動く。torch不要）。

YOLOv8 pose（ONNX）で人と体の目印（鼻・目・耳・肩）を見つけ、頭のまわりの四角を返す。
真上から撮ると顔の並び（目・鼻・口）が見えないので、顔検出では頭を見逃す。その穴を埋める。
"""
import cv2, numpy as np

SZ = 1280
_net = {}


def _load(path):
    """onnxruntime があればそれを使う（古いOpenCVではこのモデルを読めないため）。なければOpenCVで読む。"""
    if path not in _net:
        try:
            import onnxruntime as ort
            so = ort.SessionOptions(); so.intra_op_num_threads = 2
            sess = ort.InferenceSession(path, so, providers=['CPUExecutionProvider'])
            name = sess.get_inputs()[0].name
            _net[path] = lambda blob: sess.run(None, {name: blob})[0]
        except ImportError:
            net = cv2.dnn.readNetFromONNX(path)
            def run(blob):
                net.setInput(blob); return net.forward()
            _net[path] = run
    return _net[path]


def heads(img, model, conf=0.30):
    H, W = img.shape[:2]
    r = SZ / max(H, W)
    nw, nh = int(round(W * r)), int(round(H * r))
    pad = np.full((SZ, SZ, 3), 114, np.uint8)
    pad[:nh, :nw] = cv2.resize(img, (nw, nh))
    blob = cv2.dnn.blobFromImage(pad, 1 / 255.0, (SZ, SZ), swapRB=True)
    out = _load(model)(blob)[0].T  # (N, 56): cx,cy,w,h,score, 17*(x,y,c)
    out = out[out[:, 4] >= conf]
    if not len(out):
        return []
    bx = np.stack([out[:, 0] - out[:, 2] / 2, out[:, 1] - out[:, 3] / 2, out[:, 2], out[:, 3]], 1)
    keep = cv2.dnn.NMSBoxes(bx.tolist(), out[:, 4].tolist(), conf, 0.5)
    res = []
    for i in np.array(keep).flatten():
        o = out[i]
        x, y, w, h = bx[i] / r
        kp = o[5:].reshape(17, 3).copy(); kp[:, :2] /= r
        face = [p for p in kp[:5] if p[2] > 0.25]           # 鼻・目・耳
        sh = [p for p in kp[5:7] if p[2] > 0.4]             # 両肩
        shw = abs(sh[0][0] - sh[1][0]) + abs(sh[0][1] - sh[1][1]) if len(sh) == 2 else 0
        size = max(shw * 0.85, min(w, h) * 0.36, 16)  # 頭1つ分。野菜が隠れないよう小さめ
        ears = [p for p in kp[3:5] if p[2] > 0.25]
        if ears:  # 頭の中心は耳のあたり（鼻・目は顔の前の端）
            pts = ears + [p for p in kp[:3] if p[2] > 0.25]
            cx = float(np.mean([p[0] for p in ears]) * 0.7 + np.mean([p[0] for p in pts]) * 0.3)
            cy = float(np.mean([p[1] for p in ears]) * 0.7 + np.mean([p[1] for p in pts]) * 0.3)
        elif face:
            cx = float(np.mean([p[0] for p in face])); cy = float(np.mean([p[1] for p in face]))
        elif len(sh) == 2:
            # 顔の目印が無い：肩の中心から、写真の中心と反対側（上から見ると頭は外側）へ少しずらす
            mx, my = (sh[0][0] + sh[1][0]) / 2, (sh[0][1] + sh[1][1]) / 2
            vx, vy = mx - W / 2, my - H / 2; n = max(1.0, (vx * vx + vy * vy) ** 0.5)
            cx, cy = mx + vx / n * size * 0.35, my + vy / n * size * 0.35
        else:
            # 目印なし：体の四角の、写真の中心から遠い側の端を頭とみなす
            ccx, ccy = x + w / 2, y + h / 2
            vx, vy = ccx - W / 2, ccy - H / 2; n = max(1.0, (vx * vx + vy * vy) ** 0.5)
            cx = ccx + vx / n * (w / 2 - size / 2); cy = ccy + vy / n * (h / 2 - size / 2)
        s = size * 1.0   # 頭ぴったり（広げない）
        res.append((max(0, int(cx - s / 2)), max(0, int(cy - s / 2)), min(W, int(cx + s / 2)) - max(0, int(cx - s / 2)),
                    min(H, int(cy + s / 2)) - max(0, int(cy - s / 2))))
    return res


def mosaic_heads(img, model):
    """頭にだけモザイク（広げない）。かけた数を返す。"""
    n = 0
    for (x, y, w, h) in heads(img, model):
        if w < 4 or h < 4:
            continue
        cell = max(3, w // 4)  # 頭を約4×4マスに（小さく映っても誰かわからない粗さ）
        roi = img[y:y + h, x:x + w]
        s = cv2.resize(roi, (max(1, w // cell), max(1, h // cell)), interpolation=cv2.INTER_AREA)
        img[y:y + h, x:x + w] = cv2.resize(s, (w, h), interpolation=cv2.INTER_NEAREST)
        n += 1
    return n


if __name__ == '__main__':
    import sys
    im = cv2.imread(sys.argv[1]); print(mosaic_heads(im, sys.argv[2])); cv2.imwrite(sys.argv[3], im)
