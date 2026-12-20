import { useEffect, useRef, useState } from 'react'
import type { PlayerState, Track } from '../types'
import { CoverArt } from './CoverArt'
import {
  IconHeart,
  IconHeartFilled,
  IconNext,
  IconPause,
  IconPlay,
  IconPrevAlt,
  IconQueue,
  IconRepeatAll,
  IconRepeatOne,
  IconSequence,
  IconShuffle,
  IconSpeaker,
  IconVolume,
  IconVolumeLow,
  IconVolumeMute,
} from '../icons'
import { artistOrFallback, cx, formatTime } from '../utils'

interface PlayerDockProps {
  player: PlayerState
  favoriteIds: Set<string>
  progress: number
  duration: number
  volume: number
  onTogglePlay: () => void
  onPrev: () => void
  onNext: () => void
  onStop: () => void
  onModeCycle: () => void
  onSeek: (value: number) => void
  onVolumeChange: (value: number) => void
  onToggleFavorite: (track: Track) => void
  onOpenQueue: () => void
}

const modeMeta: Record<PlayerState['mode'], { label: string; icon: typeof IconSequence; active: boolean }> = {
  sequence: { label: '顺序播放', icon: IconSequence, active: false },
  repeat_all: { label: '列表循环', icon: IconRepeatAll, active: true },
  repeat_one: { label: '单曲循环', icon: IconRepeatOne, active: true },
  shuffle: { label: '随机播放', icon: IconShuffle, active: true },
}

export function PlayerDock({
  player,
  favoriteIds,
  progress,
  duration,
  volume,
  onTogglePlay,
  onPrev,
  onNext,
  onStop,
  onModeCycle,
  onSeek,
  onVolumeChange,
  onToggleFavorite,
  onOpenQueue,
}: PlayerDockProps) {
  const track = player.track
  const [dragValue, setDragValue] = useState<number | null>(null)
  const lastVolumeRef = useRef(volume > 0 ? volume : 70)
  const mode = modeMeta[player.mode] || modeMeta.sequence
  const ModeIcon = mode.icon
  const isSpeaker = player.target === 'speaker'
  const safeDuration = duration > 0 ? duration : track?.duration || 0
  const shownValue = Math.min(dragValue ?? progress, safeDuration || 0)
  const favorite = track ? favoriteIds.has(track.id) : false

  useEffect(() => {
    if (volume > 0) lastVolumeRef.current = volume
  }, [volume])

  useEffect(() => {
    setDragValue(null)
  }, [track?.id, player.play_token])

  const commitSeek = () => {
    if (dragValue === null) return
    const value = dragValue
    setDragValue(null)
    onSeek(value)
  }

  const VolumeIcon = volume === 0 ? IconVolumeMute : volume < 45 ? IconVolumeLow : IconVolume

  return (
    <footer className="player-dock" aria-label="播放控制">
      <div className="dock-track">
        <CoverArt
          src={track?.cover}
          alt={track?.title || '暂无播放'}
          seed={track ? track.title + track.artist : 'empty'}
          className={cx('dock-cover', player.playing && !isSpeaker && 'is-playing')}
        />
        <div className="dock-info">
          <div className="dock-title-line">
            <span className="dock-title">{track ? track.title : '还没有在播放'}</span>
            {isSpeaker ? (
              <span className="dock-output-badge">
                <IconSpeaker size={13} />
                小爱音箱
              </span>
            ) : null}
          </div>
          <span className="dock-artist">
            {track ? artistOrFallback(track) : '从曲库或在线搜歌里挑一首'}
          </span>
        </div>
        {track ? (
          <button
            type="button"
            className={cx('icon-btn dock-fav', favorite && 'is-liked')}
            aria-label={favorite ? '取消收藏' : '加入收藏'}
            aria-pressed={favorite}
            onClick={() => onToggleFavorite(track)}
          >
            {favorite ? <IconHeartFilled size={19} /> : <IconHeart size={19} />}
          </button>
        ) : null}
      </div>

      <div className="dock-center">
        <div className="dock-transport">
          <button
            type="button"
            className={cx('icon-btn transport-minor', mode.active && 'is-accent')}
            onClick={onModeCycle}
            title={`播放模式：${mode.label}`}
            aria-label={`播放模式：${mode.label}`}
          >
            <ModeIcon size={18} />
          </button>
          <button type="button" className="icon-btn transport-side" onClick={onPrev} title="上一首" aria-label="上一首">
            <IconPrevAlt size={20} />
          </button>
          <button
            type="button"
            className="play-button"
            onClick={onTogglePlay}
            title={player.playing ? '暂停' : '播放'}
            aria-label={player.playing ? '暂停' : '播放'}
          >
            {player.playing ? <IconPause size={23} /> : <IconPlay size={23} />}
          </button>
          <button type="button" className="icon-btn transport-side" onClick={onNext} title="下一首" aria-label="下一首">
            <IconNext size={20} />
          </button>
          <button type="button" className="icon-btn transport-minor" onClick={onStop} title="停止" aria-label="停止">
            <span className="stop-glyph" />
          </button>
        </div>
        <div className="dock-progress">
          <span className="time-label">{formatTime(shownValue)}</span>
          <div className="dial-slider">
            <input
              type="range"
              min={0}
              max={Math.max(safeDuration, 0.01)}
              step={0.1}
              value={shownValue}
              disabled={!track || isSpeaker || safeDuration <= 0}
              onChange={(event) => setDragValue(Number(event.target.value))}
              onPointerUp={commitSeek}
              onTouchEnd={commitSeek}
              onKeyUp={commitSeek}
              onBlur={commitSeek}
              aria-label="播放进度"
              title={isSpeaker ? '小爱音箱不支持拖动进度' : undefined}
              style={{ ['--range-progress' as string]: `${safeDuration > 0 ? Math.min(100, (shownValue / safeDuration) * 100) : 0}%` }}
            />
          </div>
          <span className="time-label">{formatTime(safeDuration)}</span>
        </div>
      </div>

      <div className="dock-side">
        <button
          type="button"
          className="icon-btn dock-queue-btn"
          onClick={onOpenQueue}
          title="查看播放队列"
          aria-label={`查看播放队列，共 ${player.queue.length} 首`}
        >
          <IconQueue size={19} />
          {player.queue.length > 0 ? <span className="queue-count">{player.queue.length}</span> : null}
        </button>
        <div className="volume-control">
          <button
            type="button"
            className="icon-btn"
            onClick={() => onVolumeChange(volume > 0 ? 0 : lastVolumeRef.current || 70)}
            title={volume > 0 ? '静音' : '恢复音量'}
            aria-label={volume > 0 ? '静音' : '恢复音量'}
          >
            <VolumeIcon size={19} />
          </button>
          <input
            type="range"
            min={0}
            max={100}
            step={1}
            value={volume}
            onChange={(event) => onVolumeChange(Number(event.target.value))}
            aria-label="音量"
            style={{ ['--range-progress' as string]: `${volume}%` }}
          />
          <span className="volume-value">{volume}</span>
        </div>
      </div>
    </footer>
  )
}
