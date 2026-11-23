# Stage 9: reviewed labels -> a zip of train/ and valid/ folders, each with its images and a
# COCO keypoint file (_annotations.coco.json), for Roboflow's uploader.
# The project's layout: one class `golf-club`, keypoints grip, shaft_mid, club_head (in that order).
# Both views of a swing (P<pair>_S<swing>_dtl / _faceon) go to the same split; about 15% of swings
# go to valid, chosen by a hash of the swing's name so it is the same on every run.
#
# Usage: python to_coco.py <labels.json> <rejected ids file or -> <frames dir> <out zip>
import io, json, os, sys, hashlib, zipfile
SIDE = 640
BOX_PAD = 3            # pixels of 640; version 10's boxes sit about 3 px outside the points
GRIP_BEYOND_HANDS = 0.024
from PIL import Image

labels_path, rejected_path, frames_dir, out_zip = sys.argv[1:5]
labels = json.load(open(labels_path))
rejected = set()
if rejected_path != '-':
    rejected = {line.strip() for line in open(rejected_path) if line.strip() and not line.startswith('#')}

def swing_of(clip):
    # P3_S07_faceon -> P3_S07 (two views of one swing); IMG_0216_swing04 is a swing by itself
    return clip.rsplit('_', 1)[0] if clip.endswith(('_dtl', '_faceon')) else clip

def split_of(clip):
    h = int(hashlib.sha1(swing_of(clip).encode()).hexdigest(), 16) % 100
    return 'valid' if h < 15 else 'train'

coco = {s: {'images': [], 'annotations': [], 'categories': [{
    'id': 1, 'name': 'golf-club', 'supercategory': 'none',
    'keypoints': ['grip', 'shaftmid', 'clubhead'], 'skeleton': [[1, 2], [2, 3]]}]}
    for s in ('train', 'valid')}
counts = {'train': 0, 'valid': 0, 'rejected': 0, 'missing': 0}
with zipfile.ZipFile(out_zip, 'w', zipfile.ZIP_STORED) as z:
    for l in labels:
        key = f"{l['clip']}:{l['frame']}"
        if key in rejected:
            counts['rejected'] += 1
            continue
        src = os.path.join(frames_dir, l['clip'], f"{l['frame']:05d}.jpg")
        if not os.path.exists(src):
            counts['missing'] += 1
            continue
        # Letterboxed into 640 x 640 as the app gives frames to the model: shrunk with Lanczos
        # (ClubFrameShrinker, "sharp") and fitted with black bars (Vision's .scaleFit).
        frame = Image.open(src).convert('RGB')
        W, H = frame.size
        scale = SIDE / max(W, H)
        w, h = round(W * scale), round(H * scale)
        padx, pady = (SIDE - w) / 2, (SIDE - h) / 2
        boxed = Image.new('RGB', (SIDE, SIDE), 'black')
        boxed.paste(frame.resize((w, h), Image.LANCZOS), (int(padx), int(pady)))
        def px(p):
            return (p[0] * w + int(padx), p[1] * h + int(pady))
        split = split_of(l['clip'])
        c = coco[split]
        image_id = len(c['images']) + 1
        file_name = f"s9r1_{l['clip']}_f{l['frame']:05d}.jpg"
        c['images'].append({'id': image_id, 'file_name': file_name, 'width': SIDE, 'height': SIDE})
        # Version 10 labels all three points on every club and boxes them tightly, so these do too.
        # Where the detector gave no grip (the hard frames), the grip is the wrists moved 2.4% of
        # the head-to-hands distance beyond them (the median offset from the detector's grip on
        # 362 frames; the wrists scatter about 7% of the club's length around it), and the shaft
        # point is the middle of grip and head (the detector's is a median 3.7% from it).
        head = l['head']
        grip = l['grip']
        if grip is None:
            hx, hy = l['hands']
            grip = [hx + GRIP_BEYOND_HANDS * (hx - head[0]), hy + GRIP_BEYOND_HANDS * (hy - head[1])]
        shaft = l['shaft'] or [(grip[0] + head[0]) / 2, (grip[1] + head[1]) / 2]
        def kp(p):
            x, y = px(p)
            return [round(x, 1), round(y, 1), 2]
        keypoints = kp(grip) + kp(shaft) + kp(head)
        xs, ys = keypoints[0::3], keypoints[1::3]
        bx0, by0 = max(0, min(xs) - BOX_PAD), max(0, min(ys) - BOX_PAD)
        bx1, by1 = min(SIDE, max(xs) + BOX_PAD), min(SIDE, max(ys) + BOX_PAD)
        c['annotations'].append({
            'id': len(c['annotations']) + 1, 'image_id': image_id, 'category_id': 1,
            'bbox': [round(bx0, 1), round(by0, 1), round(bx1 - bx0, 1), round(by1 - by0, 1)],
            'area': round((bx1 - bx0) * (by1 - by0), 1), 'iscrowd': 0,
            'keypoints': keypoints, 'num_keypoints': 3,
        })
        buffer = io.BytesIO()
        boxed.save(buffer, 'JPEG', quality=92)
        z.writestr(f"{split}/{file_name}", buffer.getvalue())
        counts[split] += 1
    for split, c in coco.items():
        z.writestr(f"{split}/_annotations.coco.json", json.dumps(c))
print(counts)
