"""Check encoded suite films against their timings and source UI pixels."""
import json

import numpy as np

import render_promo as r
import verify_promo as verify
from suite import EDITIONS
from suite_effects import Effects


def check(name, aspect, effects):
    stem = f'{name}-{aspect}'
    path = r.OUT_DIR / f'{stem}.mp4'
    out = r.BUILD_DIR / 'verify' / stem
    vertical = aspect == '9x16'
    chapters = EDITIONS[name][2]
    duration = 8 * len(chapters) + 8
    video, audio = verify.ffprobe(path)['streams']
    assert (video['width'], video['height']) == ((1080,1920) if vertical else (1920,1080))
    assert video['codec_name'] == 'h264' and video['pix_fmt'] == 'yuv420p'
    assert video['r_frame_rate'] == '30/1' and int(video['nb_frames']) == duration * 30
    assert (audio['codec_name'], audio['channels'], audio['sample_rate']) == ('aac',2,'48000')
    assert float(video['duration']) == float(audio['duration']) == duration
    result = verify.measure_loudness(path)
    assert -18 < result['integrated_lufs'] < -12 and result['true_peak_dbfs'] < -.5
    result['seconds'] = duration
    times = [2, *range(8,duration-4,8), duration-2]
    frames = [verify.extract_frame(path, t, out / f'{t}.png') for t in times]
    verify.make_contact_sheet(frames, list(map(str,times)), 3, 300 if vertical else 512, out/'shots.jpg')
    if 'weather' in chapters:
        start = 4+8*chapters.index('weather')
        box = (40,647,1040,1272) if vertical else (280,155,1640,1005)
        errors = []
        skies = []
        for n in range(20,240,40):
            shot = verify.extract_frame(path,start+n/30,out/f'sky-{n}.png')
            skies.append(shot)
            ui = shot.crop(box).convert('L')
            ref = effects.weather(n).resize(ui.size).convert('L')
            errors.append(round(float(np.abs(np.asarray(ui,dtype=float)-np.asarray(ref)).mean()),2))
        verify.make_contact_sheet(skies,list(r.WEATHER_ORDER),3,320 if vertical else 520,out/'weather.jpg')
        result['weather_ui_luma_mae'] = errors
        assert max(errors) < 4, errors
        center = (642,970) if vertical else (1099,594)
        spin = verify.estimate_rotation(path,start+9,start+13,center,40 if vertical else 55)
        result['vinyl_degrees_4s'] = spin['estimated_clockwise_deg']
        assert 70 < result['vinyl_degrees_4s'] < 135, spin
    return result


if __name__ == '__main__':
    effects = Effects(r.Sequence(r.RAW_DIR/'landscape'))
    for name in EDITIONS:
        for aspect in ('16x9','9x16'):
            print(name, aspect, json.dumps(check(name,aspect,effects)),flush=True)
