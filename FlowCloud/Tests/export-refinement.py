"""Export the isolated native panel preview and its comparison measurements."""
from pathlib import Path
import json
from PIL import Image

source = Path('/tmp/flowcloud-refinement-preview')
destination = Path(__file__).resolve().parent.parent.parent
report = json.loads((source / 'performance.json').read_text())
assert report['after']['p95_ms'] <= max(16, report['before']['p95_ms'] * 1.5), 'Expansion performance regressed'
paths = sorted((source / 'after' / 'frames').glob('*.png'))
assert len(paths) == 90, 'Expected 90 native panel frames'
frames = [Image.open(path).convert('RGB') for path in paths]
assert len({frame.tobytes() for frame in frames}) > 50, 'Preview did not animate'
bottom = max(frame.convert('L').point(lambda value:255 if value<20 else 0).getbbox()[3] for frame in frames)
assert bottom < frames[0].height - 24, 'The animated surface was clipped'
viewport = (0, 0, frames[0].width, min(frames[0].height, bottom + 32))
frames = [frame.crop(viewport) for frame in frames]
height = round(frames[0].height * 780 / frames[0].width)
palette = [frame.resize((780, height), Image.Resampling.LANCZOS).quantize(colors=192) for frame in frames]
animation = destination / 'FlowCloud-展开与多任务.gif'
palette[0].save(animation, save_all=True, append_images=palette[1:], duration=50, loop=0, disposal=2)
Image.open(source / 'after' / 'panel.png').crop(viewport).save(destination / 'FlowCloud-新版展开.png')
tab_report = Path('/tmp/flowcloud-refinement-tab-performance.log')
if tab_report.exists():
    report['tab_switching'] = json.loads(tab_report.read_text())
(destination / 'FlowCloud-展开性能.json').write_text(json.dumps(report, ensure_ascii=False, indent=2))
print(json.dumps(report, ensure_ascii=False, indent=2))
print(f'{animation}: {animation.stat().st_size} bytes')
