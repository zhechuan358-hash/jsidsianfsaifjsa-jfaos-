from pathlib import Path
from PIL import Image, ImageChops

root = Path(__file__).resolve().parent.parent.parent
paths = sorted((root / 'FlowCloud-本轮动效帧').glob('*.png'))
assert len(paths) == 80, 'Expected 80 native SwiftUI frames'
frames = [Image.open(path).convert('RGB') for path in paths]
assert len({frame.tobytes() for frame in frames}) > 60, 'Animation frames must change'
# Check both the persistent HUD and the three task tracks, not just text changes.
for name, bounds in [('HUD', (250, 0, 790, 64)), ('tracks', (155, 320, 840, 625))]:
    changed = sum(ImageChops.difference(frames[0].crop(bounds), frame.crop(bounds)).getbbox() is not None for frame in frames[1:])
    assert changed > 60, f'{name} must animate continuously'
    print(f'{name}: {changed}/79 changing frames')
height = round(frames[0].height * 780 / frames[0].width)
palette = [frame.resize((780, height)).quantize(colors=128) for frame in frames]
destination = root / 'FlowCloud-多任务持续动效.gif'
palette[0].save(destination, save_all=True, append_images=palette[1:], duration=50, loop=0, disposal=2)
print(f'{destination}: 4 seconds, 20 fps, {destination.stat().st_size} bytes')
