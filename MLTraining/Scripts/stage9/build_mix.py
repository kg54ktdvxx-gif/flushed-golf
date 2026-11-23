# Stage 9: the fine-tuning set, in Ultralytics' YOLO pose layout.
#   - version 10's training images: one augmented copy per source image (Roboflow names copies
#     "<source>.rf.<hash>.jpg"), up to V10_TRAIN of them, chosen at random with a fixed seed
#   - version 10's valid images: all of them, so the score is comparable with version 10's
#   - the new reviewed frames (to_coco.py's zip), converted from COCO keypoints to YOLO lines;
#     the training ones are listed NEW_REPEAT times so they carry weight against version 10's
# Images are linked, not copied. Writes <out>/data.yaml and the list files.
#
# Usage: python build_mix.py <v10 export dir> <new frames zip> <out dir>
import json, os, random, sys, zipfile, collections

v10_dir, new_zip, out = sys.argv[1:4]
V10_TRAIN, NEW_REPEAT, SEED = 3000, 2, 9
random.seed(SEED)
os.makedirs(out, exist_ok=True)

def v10_split(split):
    img_dir = os.path.join(v10_dir, split, 'images')
    return sorted(os.path.join(img_dir, f) for f in os.listdir(img_dir) if f.lower().endswith(('.jpg', '.jpeg', '.png')))

train_all = v10_split('train')
by_source = collections.defaultdict(list)
for p in train_all:
    by_source[os.path.basename(p).split('.rf.')[0]].append(p)
one_each = [random.choice(v) for v in by_source.values()]
random.shuffle(one_each)
v10_train = sorted(one_each[:V10_TRAIN])
v10_valid = v10_split('valid')

# New frames: unpack images and write YOLO pose labels next to them
new_root = os.path.join(out, 'new')
counts = {}
with zipfile.ZipFile(new_zip) as z:
    for split in ('train', 'valid'):
        name = f'{split}/_annotations.coco.json'
        if name not in z.namelist():
            counts[split] = 0
            continue
        coco = json.loads(z.read(name))
        img_dir, lbl_dir = os.path.join(new_root, split, 'images'), os.path.join(new_root, split, 'labels')
        os.makedirs(img_dir, exist_ok=True); os.makedirs(lbl_dir, exist_ok=True)
        anns = {a['image_id']: a for a in coco['annotations']}
        for im in coco['images']:
            a = anns[im['id']]
            W, H = im['width'], im['height']
            with open(os.path.join(img_dir, im['file_name']), 'wb') as f:
                f.write(z.read(f"{split}/{im['file_name']}"))
            x, y, w, h = a['bbox']
            parts = [0, (x + w / 2) / W, (y + h / 2) / H, w / W, h / H]
            k = a['keypoints']
            for i in range(3):
                kx, ky, v = k[3 * i:3 * i + 3]
                parts += [kx / W, ky / H, v] if v else [0, 0, 0]
            stem = os.path.splitext(im['file_name'])[0]
            with open(os.path.join(lbl_dir, stem + '.txt'), 'w') as f:
                f.write(' '.join(f'{p:.6f}' if isinstance(p, float) else str(p) for p in parts) + '\n')
        counts[split] = len(coco['images'])

def listed(split):
    d = os.path.join(new_root, split, 'images')
    return sorted(os.path.join(d, f) for f in os.listdir(d)) if os.path.isdir(d) else []

new_train, new_valid = listed('train'), listed('valid')
train_list = v10_train + new_train * NEW_REPEAT
random.shuffle(train_list)
with open(os.path.join(out, 'train.txt'), 'w') as f: f.write('\n'.join(train_list) + '\n')
with open(os.path.join(out, 'valid.txt'), 'w') as f: f.write('\n'.join(v10_valid + new_valid) + '\n')
with open(os.path.join(out, 'valid_v10.txt'), 'w') as f: f.write('\n'.join(v10_valid) + '\n')
with open(os.path.join(out, 'valid_new.txt'), 'w') as f: f.write('\n'.join(new_valid) + '\n')
# data.yaml validates on both during training; the other two are for score.py, one set each
for yaml_name, val in (('data.yaml', 'valid.txt'), ('data_valid_v10.yaml', 'valid_v10.txt'), ('data_valid_new.yaml', 'valid_new.txt')):
    with open(os.path.join(out, yaml_name), 'w') as f:
        f.write(f"""path: {out}
train: train.txt
val: {val}
kpt_shape: [3, 3]
flip_idx: [0, 1, 2]
names:
  0: golf-club
""")
print({'v10 sources': len(by_source), 'v10 train used': len(v10_train), 'v10 valid': len(v10_valid),
       'new train': len(new_train), 'new valid': len(new_valid), 'train list': len(train_list)})
