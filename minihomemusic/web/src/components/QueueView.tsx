import { useEffect, useMemo, useState } from 'react'
import type { PlayerState, Track } from '../types'
import { CoverArt } from './CoverArt'
import { IconHeart, IconHeartFilled, IconSearch, IconTrash } from '../icons'
import { artistOrFallback, cx, formatTime, formatTotalDuration } from '../utils'

interface QueueViewProps {
  player: PlayerState
  favoriteIds: Set<string>
  onPlayAt: (index: number) => void
  onRemove: (index: number) => void
  onClear: () => void
  onToggleFavorite: (track: Track) => void
  onGoLibrary: () => void
  onGoSearch: () => void
}

export function QueueView({
  player,
  favoriteIds,
  onPlayAt,
  onRemove,
  onClear,
  onToggleFavorite,
  onGoLibrary,
  onGoSearch,
}: QueueViewProps) {
  const [confirming, setConfirming] = useState(false)
  const queue = player.queue
  const totalDuration = useMemo(
    () => queue.reduce((sum, track) => sum + (track.duration || 0), 0),
    [queue],
  )

  useEffect(() => {
    if (!confirming) return
    const onKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setConfirming(false)
    }
    window.addEventListener('keydown', onKey)
    return () => window.removeEventListener('keydown', onKey)
  }, [confirming])

  return (
    <div className="page queue-page">
      {queue.length === 0 ? (
        <div className="empty-state queue-empty">
          <div className="empty-art" aria-hidden="true">
            <span className="empty-disc" />
            <span className="empty-wave" />
          </div>
          <h3>队列里还没有歌</h3>
          <p>从音乐库选一张歌单，或在在线搜歌里找到喜欢的声音。</p>
          <div className="empty-actions">
            <button type="button" className="btn btn-primary" onClick={onGoLibrary}>
              去音乐库
            </button>
            <button type="button" className="btn btn-outline" onClick={onGoSearch}>
              <IconSearch size={16} />
              在线搜歌
            </button>
          </div>
        </div>
      ) : (
        <>
          <div className="queue-header">
            <div>
              <p className="hero-kicker">播放队列</p>
              <h1>接下来播放</h1>
              <p className="hero-meta">
                共 {queue.length} 首歌曲
                {totalDuration > 0 ? ` · 约 ${formatTotalDuration(totalDuration)}` : ''}
              </p>
            </div>
            <button type="button" className="btn btn-danger-ghost" onClick={() => setConfirming(true)}>
              <IconTrash size={16} />
              清空队列
            </button>
          </div>
          <div className="track-table" role="table" aria-label="播放队列">
            <div className="track-head" role="row">
              <span role="columnheader">#</span>
              <span role="columnheader">歌曲</span>
              <span role="columnheader">专辑</span>
              <span role="columnheader">时长</span>
              <span role="columnheader" aria-label="操作" />
            </div>
            {queue.map((track, index) => {
              const active = player.index === index && player.track?.id === track.id
              const isFavorite = favoriteIds.has(track.id)
              return (
                <div
                  key={`${track.id}-${index}`}
                  role="row"
                  tabIndex={0}
                  className={cx('track-row', active && 'is-active', active && player.playing && 'is-playing')}
                  onClick={() => onPlayAt(index)}
                  onKeyDown={(event) => {
                    if (event.key === 'Enter' || event.key === ' ') {
                      event.preventDefault()
                      onPlayAt(index)
                    }
                  }}
                  aria-label={`播放 ${track.title}`}
                >
                  <span className="track-index">
                    {active && player.playing ? (
                      <span className="eq-bars" aria-label="正在播放">
                        <i />
                        <i />
                        <i />
                      </span>
                    ) : (
                      String(index + 1).padStart(2, '0')
                    )}
                  </span>
                  <span className="track-main">
                    <CoverArt src={track.cover} alt={track.title} seed={track.title + track.artist} className="track-cover" />
                    <span className="track-copy">
                      <span className="track-title-line">
                        <span className="track-title">{track.title}</span>
                        {track.type === 'online' ? <span className="badge-online">在线</span> : null}
                      </span>
                      <span className="track-artist">{artistOrFallback(track)}</span>
                    </span>
                  </span>
                  <span className="track-album">{track.album || '—'}</span>
                  <span className="track-time">{track.duration > 0 ? formatTime(track.duration) : '--:--'}</span>
                  <span className="track-actions">
                    <button
                      type="button"
                      className={cx('icon-btn track-fav', isFavorite && 'is-liked')}
                      aria-label={isFavorite ? '取消收藏' : '加入收藏'}
                      aria-pressed={isFavorite}
                      title={isFavorite ? '取消收藏' : '加入收藏'}
                      onClick={(event) => {
                        event.stopPropagation()
                        onToggleFavorite(track)
                      }}
                      onKeyDown={(event) => event.stopPropagation()}
                    >
                      {isFavorite ? <IconHeartFilled size={18} /> : <IconHeart size={18} />}
                    </button>
                    <button
                      type="button"
                      className="icon-btn queue-remove"
                      aria-label={`从队列移除 ${track.title}`}
                      title="从队列移除"
                      onClick={(event) => {
                        event.stopPropagation()
                        onRemove(index)
                      }}
                      onKeyDown={(event) => event.stopPropagation()}
                    >
                      <IconTrash size={17} />
                    </button>
                  </span>
                </div>
              )
            })}
          </div>
        </>
      )}

      {confirming ? (
        <div className="modal-backdrop" role="presentation" onClick={() => setConfirming(false)}>
          <div
            className="modal-card"
            role="dialog"
            aria-modal="true"
            aria-labelledby="clear-queue-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="clear-queue-title">清空播放队列？</h3>
            <p>队列中的 {queue.length} 首歌曲会被移除，当前播放也会停止。收藏的歌曲不受影响。</p>
            <div className="modal-actions">
              <button type="button" className="btn btn-outline" onClick={() => setConfirming(false)}>
                取消
              </button>
              <button
                type="button"
                className="btn btn-danger"
                onClick={() => {
                  setConfirming(false)
                  onClear()
                }}
              >
                清空队列
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </div>
  )
}
