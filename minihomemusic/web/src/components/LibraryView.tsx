import { useEffect, useMemo, useState } from 'react'
import { api } from '../api'
import type { AIRecommendTheme, Playlist, PlayerState, Track } from '../types'
import { CoverArt } from './CoverArt'
import { IconCopy, IconFolder, IconHeart, IconHeartFilled, IconMove, IconPlay, IconPlus, IconRefresh, IconSearch, IconSettings, IconShuffle, IconSparkles, IconTrash } from '../icons'
import { artistOrFallback, cx, formatTime, formatTotalDuration, playlistKindLabel, playlistThemeBadges, themesForPlaylist } from '../utils'

interface LibraryViewProps {
  playlist?: Playlist
  playlists: Playlist[]
  recommendThemes: AIRecommendTheme[]
  tracks: Track[]
  loading: boolean
  error: string
  scanning: boolean
  scanError?: string
  musicPath: string
  player: PlayerState
  favoriteIds: Set<string>
  onPlayQueue: (queue: Track[], index: number) => void
  onPlayAll: (shuffle: boolean) => void
  onToggleFavorite: (track: Track) => void
  onRefreshLibrary: () => void
  onReload: () => void
  onSelectPlaylist: (id: string) => void
  onOpenSettings: () => void
  onManagePlaylists: () => void
  onManageAIThemes: () => void
  onCreateAITheme: () => void
  onDeleteAITheme: (themeId: string) => void
  onSettingsReload: () => Promise<void>
  onToast: (kind: 'success' | 'error' | 'info', text: string) => void
}

export function LibraryView({
  playlist,
  playlists,
  recommendThemes,
  tracks,
  loading,
  error,
  scanning,
  scanError,
  musicPath,
  player,
  favoriteIds,
  onPlayQueue,
  onPlayAll,
  onToggleFavorite,
  onRefreshLibrary,
  onReload,
  onSelectPlaylist,
  onOpenSettings,
  onManagePlaylists,
  onManageAIThemes,
  onCreateAITheme,
  onDeleteAITheme,
  onSettingsReload,
  onToast,
}: LibraryViewProps) {
  const [filter, setFilter] = useState('')
  const [transferTrack, setTransferTrack] = useState<Track | null>(null)
  const [transferMode, setTransferMode] = useState<'move' | 'copy'>('move')
  const [transferTarget, setTransferTarget] = useState('')
  const [deleteTrack, setDeleteTrack] = useState<Track | null>(null)
  const [showCreateFolder, setShowCreateFolder] = useState(false)
  const [newFolderName, setNewFolderName] = useState('')
  const [showDeleteFolder, setShowDeleteFolder] = useState(false)
  const [manageBusy, setManageBusy] = useState(false)
  const [manageError, setManageError] = useState('')
  const [recommendRefreshing, setRecommendRefreshing] = useState(false)

  const playlistThemes = useMemo(
    () => (playlist ? themesForPlaylist(playlist, recommendThemes) : []),
    [playlist, recommendThemes],
  )
  const playlistIsAI = playlistThemes.length > 0
  const playlistScheduled = playlistThemes.some((theme) => theme.schedule_enabled)
  const isLocalFolderPlaylist = playlist?.kind === 'folder' && !playlistIsAI
  const PlaylistKickerIcon = playlistIsAI ? IconSparkles : isLocalFolderPlaylist ? IconFolder : null
  const systemPlaylists = playlists.filter((item) => item.kind !== 'folder')
  const folderPlaylists = playlists.filter((item) => item.kind === 'folder')
  const aiPlaylists = folderPlaylists.filter((item) => themesForPlaylist(item, recommendThemes).length > 0)
  const localFolderPlaylists = folderPlaylists.filter(
    (item) => themesForPlaylist(item, recommendThemes).length === 0,
  )

  useEffect(() => {
    setFilter('')
  }, [playlist?.id])

  useEffect(() => {
    setTransferTrack(null)
    setDeleteTrack(null)
    setShowDeleteFolder(false)
    setShowCreateFolder(false)
    setManageError('')
  }, [playlist?.id])

  const filtered = useMemo(() => {
    const tokens = filter.trim().toLowerCase().split(/\s+/).filter(Boolean)
    if (tokens.length === 0) return tracks
    return tracks.filter((track) => {
      const haystack = [track.title, track.artist, track.album, track.filename, track.playlist_name]
        .join('\n')
        .toLowerCase()
      return tokens.every((token) => haystack.includes(token))
    })
  }, [filter, tracks])

  const totalDuration = useMemo(
    () => filtered.reduce((sum, track) => sum + (track.duration || 0), 0),
    [filtered],
  )

  const heroCover = tracks[0]?.cover
  const title = playlist?.name || '全部歌曲'
  const isPlayingFromThisList = player.playing && player.track !== null
  const emptyLibrary = tracks.length === 0 && !loading && !filter
  const isFolderPlaylist = playlist?.kind === 'folder'
  const canManageFolder = isFolderPlaylist && playlist?.id !== 'uncategorized'
  const canManageTracks = isFolderPlaylist
  const folderTargets = useMemo(
    () => playlists.filter((item) => item.kind === 'folder' && item.id !== playlist?.id),
    [playlists, playlist?.id],
  )

  const openTransfer = (track: Track, mode: 'move' | 'copy') => {
    setTransferTrack(track)
    setTransferMode(mode)
    setTransferTarget(folderTargets[0]?.id || '')
    setManageError('')
  }

  const submitTransfer = async () => {
    if (!transferTrack || !transferTarget || manageBusy) return
    setManageBusy(true)
    setManageError('')
    try {
      if (transferMode === 'move') {
        await api.moveLibraryTrack(transferTrack.id, transferTarget)
      } else {
        await api.copyLibraryTrack(transferTrack.id, transferTarget)
      }
      setTransferTrack(null)
      onToast('success', transferMode === 'move' ? '歌曲已移动到目标歌单' : '歌曲已复制到目标歌单')
      onReload()
    } catch (err) {
      setManageError(err instanceof Error ? err.message : transferMode === 'move' ? '移动歌曲失败' : '复制歌曲失败')
    } finally {
      setManageBusy(false)
    }
  }

  const submitDeleteTrack = async () => {
    if (!deleteTrack || manageBusy) return
    setManageBusy(true)
    setManageError('')
    try {
      await api.deleteLibraryTrack(deleteTrack.id)
      setDeleteTrack(null)
      onToast('success', `已删除歌曲《${deleteTrack.title}》`)
      onReload()
    } catch (err) {
      setManageError(err instanceof Error ? err.message : '删除歌曲失败')
    } finally {
      setManageBusy(false)
    }
  }

  const submitCreateFolder = async () => {
    if (manageBusy) return
    const name = newFolderName.trim()
    if (!name) {
      setManageError('请输入文件夹歌单名称')
      return
    }
    setManageBusy(true)
    setManageError('')
    try {
      const result = await api.createFolderPlaylist(name)
      setShowCreateFolder(false)
      setNewFolderName('')
      onToast('success', `文件夹歌单「${result.playlist.name}」已创建`)
      onSelectPlaylist(result.playlist.id)
      onReload()
    } catch (err) {
      setManageError(err instanceof Error ? err.message : '创建文件夹歌单失败')
    } finally {
      setManageBusy(false)
    }
  }

  const submitDeleteFolder = async () => {
    if (!playlist || manageBusy || !canManageFolder) return
    setManageBusy(true)
    setManageError('')
    try {
      await api.deleteFolderPlaylist(playlist.id)
      setShowDeleteFolder(false)
      onToast('success', `文件夹歌单「${playlist.name}」已删除`)
      onSelectPlaylist('all')
      onReload()
    } catch (err) {
      setManageError(err instanceof Error ? err.message : '删除文件夹歌单失败')
    } finally {
      setManageBusy(false)
    }
  }

  const refreshAIPlaylist = async () => {
    if (recommendRefreshing || playlistThemes.length === 0) return
    setRecommendRefreshing(true)
    try {
      let added = 0
      let skipped = 0
      let failed = 0
      const messages: string[] = []
      for (const theme of playlistThemes) {
        const result = await api.refreshSmartRecommendations(theme.id)
        added += result.added || 0
        skipped += result.skipped || 0
        failed += result.failed || 0
        if (result.message) messages.push(result.message)
      }
      await onSettingsReload()
      const summary =
        playlistThemes.length === 1 && messages[0]
          ? messages[0]
          : `AI 推荐歌单已刷新：新增 ${added} 首，已缓存 ${skipped} 首${failed > 0 ? `，失败 ${failed} 首` : ''}`
      onToast(failed > 0 ? 'info' : 'success', summary)
      onReload()
    } catch (err) {
      onToast('error', err instanceof Error ? err.message : '刷新 AI 推荐歌单失败')
    } finally {
      setRecommendRefreshing(false)
    }
  }

  const renderMobileChip = (item: Playlist) => {
    const badges = playlistThemeBadges(item, recommendThemes)
    return (
      <button
        key={item.id}
        type="button"
        className={cx('mobile-chip', item.id === playlist?.id && 'is-active')}
        onClick={() => onSelectPlaylist(item.id)}
      >
        <span className="mobile-chip-name">{item.name}</span>
        {badges.ai ? <span className="mobile-chip-badge is-ai">AI</span> : null}
        {badges.scheduled ? <span className="mobile-chip-badge is-scheduled">定时</span> : null}
        <span className="mobile-chip-count">{item.count}</span>
      </button>
    )
  }

  return (
    <div className="page library-page">
      <div className="mobile-playlist-groups" aria-label="选择歌单">
        <div className="mobile-playlists">{systemPlaylists.map(renderMobileChip)}</div>
        {recommendThemes.length > 0 ? (
          <div className="mobile-playlist-group">
            <div className="mobile-group-head">
              <span>AI 推荐主题</span>
              <button type="button" className="text-link" onClick={onManageAIThemes}>
                管理主题
              </button>
            </div>
            {aiPlaylists.length > 0 ? (
              <div className="mobile-playlists">{aiPlaylists.map(renderMobileChip)}</div>
            ) : (
              <p className="mobile-group-empty">暂无歌单</p>
            )}
          </div>
        ) : null}
        <div className="mobile-playlist-group">
          <div className="mobile-group-head">
            <span>本地文件夹歌单</span>
            <button type="button" className="text-link" onClick={onManagePlaylists}>
              管理歌单
            </button>
          </div>
          {localFolderPlaylists.length > 0 ? (
            <div className="mobile-playlists">{localFolderPlaylists.map(renderMobileChip)}</div>
          ) : (
            <p className="mobile-group-empty">暂无歌单</p>
          )}
        </div>
      </div>

      <section className="library-hero">
        <div
          className={cx(
            'hero-disc',
            playlistIsAI && 'is-ai-theme',
            isLocalFolderPlaylist && 'is-local-folder',
            isPlayingFromThisList && 'is-spinning',
          )}
        >
          {playlistIsAI ? (
            <span className="hero-type-icon hero-ai-icon" aria-hidden="true">
              <IconSparkles />
              <span className="hero-ai-monogram">AI</span>
            </span>
          ) : isLocalFolderPlaylist ? (
            <span className="hero-type-icon hero-folder-icon" aria-hidden="true">
              <IconFolder />
            </span>
          ) : (
            <>
              <CoverArt
                src={heroCover}
                alt={title}
                rounded="circle"
                seed={title}
                className="hero-disc-cover"
              />
              <span className="hero-disc-hole" aria-hidden="true" />
            </>
          )}
        </div>
        <div className="hero-copy">
          <p className="hero-kicker">
            <span className="hero-kicker-label">
              {PlaylistKickerIcon ? <PlaylistKickerIcon size={15} /> : null}
              {playlistIsAI ? 'AI推荐主题' : playlist ? playlistKindLabel(playlist.kind) : '本地曲库'}
            </span>
            {playlistScheduled ? (
              <span className="hero-schedule-badge" title="已启用定时刷新">
                定时刷新
              </span>
            ) : null}
          </p>
          <h1>{title}</h1>
          <p className="hero-meta">
            {tracks.length} 首歌曲
            {totalDuration > 0 ? ` · 共 ${formatTotalDuration(totalDuration)}` : ''}
            {scanning ? ' · 正在扫描曲库…' : ''}
          </p>
          <div className="hero-actions">
            <button
              type="button"
              className="btn btn-primary"
              onClick={() => onPlayAll(false)}
              disabled={tracks.length === 0}
            >
              <IconPlay size={17} />
              播放全部
            </button>
            <button
              type="button"
              className="btn btn-outline"
              onClick={() => onPlayAll(true)}
              disabled={tracks.length === 0}
            >
              <IconShuffle size={17} />
              随机播放
            </button>
            {playlistIsAI ? (
              <>
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={() => void refreshAIPlaylist()}
                  disabled={recommendRefreshing}
                  title="通过 AI 重新推荐并下载歌曲到此歌单"
                >
                  <IconRefresh size={16} className={recommendRefreshing ? 'spin' : undefined} />
                  {recommendRefreshing ? '刷新中…' : '刷新歌单'}
                </button>
                <button
                  type="button"
                  className="btn btn-ghost"
                  onClick={onCreateAITheme}
                  title="新增 AI 推荐主题"
                >
                  <IconPlus size={16} />
                  新增主题
                </button>
                <button
                  type="button"
                  className="btn btn-ghost folder-delete-btn"
                  onClick={() => onDeleteAITheme(playlistThemes[0]?.id || '')}
                  title="删除当前 AI 推荐主题"
                >
                  <IconTrash size={16} />
                  删除主题
                </button>
              </>
            ) : (
              <>
                <button
                  type="button"
                  className="btn btn-ghost"
                  onClick={() => {
                    setNewFolderName('')
                    setManageError('')
                    setShowCreateFolder(true)
                  }}
                  title="新建文件夹歌单"
                >
                  <IconPlus size={16} />
                  新建歌单
                </button>
                {canManageFolder ? (
                  <button
                    type="button"
                    className="btn btn-ghost folder-delete-btn"
                    onClick={() => {
                      setManageError('')
                      setShowDeleteFolder(true)
                    }}
                    title="删除当前文件夹歌单"
                  >
                    <IconTrash size={16} />
                    删除歌单
                  </button>
                ) : null}
              </>
            )}
            <button
              type="button"
              className="btn btn-ghost"
              onClick={onRefreshLibrary}
              disabled={scanning}
              title="重新扫描音乐目录"
            >
              <IconRefresh size={16} className={scanning ? 'spin' : undefined} />
              {scanning ? '扫描中' : '刷新曲库'}
            </button>
            {playlistIsAI ? (
              <button
                type="button"
                className="btn btn-ghost"
                onClick={onManageAIThemes}
                title="管理 AI 推荐主题"
              >
                <IconSettings size={16} />
                管理主题
              </button>
            ) : (
              <button
                type="button"
                className="btn btn-ghost"
                onClick={onManagePlaylists}
                title="管理本地文件夹歌单"
              >
                <IconSettings size={16} />
                管理歌单
              </button>
            )}
          </div>
        </div>
      </section>

      {scanError ? (
        <div className="banner banner-error" role="alert">
          <span>曲库扫描失败：{scanError}</span>
          <button type="button" className="text-link" onClick={onRefreshLibrary}>
            重试
          </button>
        </div>
      ) : null}

      {error ? (
        <div className="banner banner-error" role="alert">
          <span>加载歌曲失败：{error}</span>
          <button type="button" className="text-link" onClick={onReload}>
            重试
          </button>
        </div>
      ) : null}

      <div className="track-toolbar">
        <label className="search-box library-search">
          <IconSearch size={17} />
          <input
            type="search"
            value={filter}
            onChange={(event) => setFilter(event.target.value)}
            placeholder="在当前歌单中筛选歌名、歌手或专辑"
            aria-label="在当前歌单中筛选"
          />
        </label>
        <span className="toolbar-count">
          {filter ? `筛选出 ${filtered.length} 首` : `${filtered.length} 首歌曲`}
          {loading ? ' · 载入中…' : ''}
        </span>
      </div>

      {loading && tracks.length === 0 ? (
        <div className="track-table is-loading" aria-label="正在载入歌曲">
          {Array.from({ length: 5 }).map((_, index) => (
            <div className="track-skeleton" key={index}>
              <span className="skeleton skeleton-square" />
              <span className="skeleton skeleton-line" style={{ width: `${38 + (index % 3) * 12}%` }} />
              <span className="skeleton skeleton-line short" />
            </div>
          ))}
        </div>
      ) : emptyLibrary ? (
        <div className="empty-state">
          <div className="empty-art" aria-hidden="true">
            <span className="empty-disc" />
            <span className="empty-wave" />
          </div>
          {listeningState(
            playlist,
            scanning,
            musicPath,
            onOpenSettings,
            onRefreshLibrary,
            onSelectPlaylist,
            playlistIsAI,
            () => void refreshAIPlaylist(),
            recommendRefreshing,
          )}
        </div>
      ) : filtered.length === 0 ? (
        <div className="empty-state is-compact">
          <div className="empty-art small" aria-hidden="true">
            <span className="empty-disc" />
          </div>
          <h3>没有找到匹配的歌曲</h3>
          <p>换一个关键词，或在当前歌单里清空筛选。</p>
          {filter ? (
            <button type="button" className="btn btn-outline" onClick={() => setFilter('')}>
              清空筛选
            </button>
          ) : null}
        </div>
      ) : (
        <div
          className={cx('track-table', loading && 'is-refreshing', canManageTracks && 'has-folder-actions')}
          role="table"
          aria-label={`${title} 歌曲列表`}
        >
          <div className="track-head" role="row">
            <span role="columnheader">#</span>
            <span role="columnheader">歌曲</span>
            <span role="columnheader">专辑</span>
            <span role="columnheader">时长</span>
            <span role="columnheader" aria-label="操作" />
          </div>
          {filtered.map((track, index) => {
            const active = player.track?.id === track.id
            const isFavorite = favoriteIds.has(track.id)
            return (
              <div
                key={track.id}
                role="row"
                tabIndex={0}
                className={cx('track-row', active && 'is-active', active && player.playing && 'is-playing')}
                onClick={() => onPlayQueue(filtered, index)}
                onKeyDown={(event) => {
                  if (event.key === 'Enter' || event.key === ' ') {
                    event.preventDefault()
                    onPlayQueue(filtered, index)
                  }
                }}
                aria-label={`播放 ${track.title}`}
              >
                <span className="track-index" role="cell">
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
                <span className="track-main" role="cell">
                  <CoverArt
                    src={track.cover}
                    alt={track.title}
                    seed={track.title + track.artist}
                    className="track-cover"
                  />
                  <span className="track-copy">
                    <span className="track-title-line">
                      <span className="track-title">{track.title}</span>
                      {track.type === 'online' ? <span className="badge-online">在线</span> : null}
                    </span>
                    <span className="track-artist">
                      {artistOrFallback(track)}
                      {playlist?.id === 'all' && track.playlist_name && track.playlist_name !== '未分类' ? (
                        <span className="track-folder"> · {track.playlist_name}</span>
                      ) : null}
                    </span>
                  </span>
                </span>
                <span className="track-album" role="cell">
                  {track.album || '—'}
                </span>
                <span className="track-time" role="cell">
                  {track.duration > 0 ? formatTime(track.duration) : '--:--'}
                </span>
                <span className="track-actions" role="cell">
                  {canManageTracks && track.type === 'local' ? (
                    <>
                      <button
                        type="button"
                        className="icon-btn track-action"
                        aria-label={`移动 ${track.title}`}
                        title="移动到其他歌单"
                        onClick={(event) => {
                          event.stopPropagation()
                          openTransfer(track, 'move')
                        }}
                        onKeyDown={(event) => event.stopPropagation()}
                      >
                        <IconMove size={17} />
                      </button>
                      <button
                        type="button"
                        className="icon-btn track-action"
                        aria-label={`复制 ${track.title}`}
                        title="复制到其他歌单"
                        onClick={(event) => {
                          event.stopPropagation()
                          openTransfer(track, 'copy')
                        }}
                        onKeyDown={(event) => event.stopPropagation()}
                      >
                        <IconCopy size={17} />
                      </button>
                      <button
                        type="button"
                        className="icon-btn track-action track-delete"
                        aria-label={`删除 ${track.title}`}
                        title="删除歌曲文件"
                        onClick={(event) => {
                          event.stopPropagation()
                          setManageError('')
                          setDeleteTrack(track)
                        }}
                        onKeyDown={(event) => event.stopPropagation()}
                      >
                        <IconTrash size={17} />
                      </button>
                    </>
                  ) : null}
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
                </span>
              </div>
            )
          })}
        </div>
      )}

      {transferTrack ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            if (!manageBusy) setTransferTrack(null)
          }}
        >
          <div
            className="modal-card"
            role="dialog"
            aria-modal="true"
            aria-labelledby="transfer-track-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="transfer-track-title">{transferMode === 'move' ? '移动歌曲' : '复制歌曲'}</h3>
            <p className="download-track-name">
              《{transferTrack.title}》
              {transferTrack.artist ? ` - ${transferTrack.artist}` : ''}
            </p>
            <form
              className="download-form"
              onSubmit={(event) => {
                event.preventDefault()
                void submitTransfer()
              }}
            >
              <label className="field">
                <span>目标文件夹歌单</span>
                <select
                  value={transferTarget}
                  onChange={(event) => setTransferTarget(event.target.value)}
                  disabled={manageBusy || folderTargets.length === 0}
                  autoFocus
                >
                  {folderTargets.length === 0 ? (
                    <option value="">暂无其他文件夹歌单</option>
                  ) : null}
                  {folderTargets.map((item) => (
                    <option key={item.id} value={item.id}>
                      {item.name}（{item.count} 首）
                    </option>
                  ))}
                </select>
                <small>
                  {folderTargets.length === 0
                    ? '请先点击“新建歌单”创建其他文件夹歌单。'
                    : transferMode === 'move'
                      ? '歌曲文件会从当前歌单目录移动到目标歌单目录。'
                      : '原歌曲会保留，同时在目标歌单目录生成一份副本。'}
                </small>
              </label>
              {manageError ? (
                <p className="field-error" role="alert">
                  {manageError}
                </p>
              ) : null}
              <div className="modal-actions">
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={() => setTransferTrack(null)}
                  disabled={manageBusy}
                >
                  取消
                </button>
                <button
                  type="submit"
                  className="btn btn-primary"
                  disabled={manageBusy || !transferTarget}
                >
                  {manageBusy ? '处理中…' : transferMode === 'move' ? '确认移动' : '确认复制'}
                </button>
              </div>
            </form>
          </div>
        </div>
      ) : null}

      {deleteTrack ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            if (!manageBusy) setDeleteTrack(null)
          }}
        >
          <div
            className="modal-card"
            role="dialog"
            aria-modal="true"
            aria-labelledby="delete-track-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="delete-track-title">删除歌曲？</h3>
            <p>
              将从文件夹歌单中删除《{deleteTrack.title}》对应的本地音频文件，此操作无法恢复。
            </p>
            {manageError ? (
              <p className="field-error" role="alert">
                {manageError}
              </p>
            ) : null}
            <div className="modal-actions">
              <button
                type="button"
                className="btn btn-outline"
                onClick={() => setDeleteTrack(null)}
                disabled={manageBusy}
              >
                取消
              </button>
              <button
                type="button"
                className="btn btn-danger"
                onClick={() => void submitDeleteTrack()}
                disabled={manageBusy}
              >
                {manageBusy ? '删除中…' : '删除歌曲'}
              </button>
            </div>
          </div>
        </div>
      ) : null}

      {showCreateFolder ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            if (!manageBusy) setShowCreateFolder(false)
          }}
        >
          <div
            className="modal-card"
            role="dialog"
            aria-modal="true"
            aria-labelledby="create-folder-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="create-folder-title">新建文件夹歌单</h3>
            <p>将在音乐目录下创建一个新的文件夹作为歌单，可用于移动或复制歌曲。</p>
            <form
              className="download-form"
              onSubmit={(event) => {
                event.preventDefault()
                void submitCreateFolder()
              }}
            >
              <label className="field">
                <span>歌单名称</span>
                <input
                  type="text"
                  value={newFolderName}
                  onChange={(event) => setNewFolderName(event.target.value)}
                  placeholder="例如：华语、轻音乐"
                  disabled={manageBusy}
                  autoFocus
                  spellCheck={false}
                />
                <small>名称不能包含 / 或 \，不能以点开头，也不能与已有文件夹重名。</small>
              </label>
              {manageError ? (
                <p className="field-error" role="alert">
                  {manageError}
                </p>
              ) : null}
              <div className="modal-actions">
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={() => setShowCreateFolder(false)}
                  disabled={manageBusy}
                >
                  取消
                </button>
                <button type="submit" className="btn btn-primary" disabled={manageBusy}>
                  {manageBusy ? '创建中…' : '创建歌单'}
                </button>
              </div>
            </form>
          </div>
        </div>
      ) : null}

      {showDeleteFolder && playlist && canManageFolder ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            if (!manageBusy) setShowDeleteFolder(false)
          }}
        >
          <div
            className="modal-card"
            role="dialog"
            aria-modal="true"
            aria-labelledby="delete-folder-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="delete-folder-title">删除文件夹歌单？</h3>
            <p>
              {playlist.count > 0
                ? `确定删除文件夹歌单「${playlist.name}」吗？其中的 ${playlist.count} 首歌曲文件也会一并删除，此操作无法恢复。`
                : `确定删除空的文件夹歌单「${playlist.name}」吗？`}
            </p>
            {manageError ? (
              <p className="field-error" role="alert">
                {manageError}
              </p>
            ) : null}
            <div className="modal-actions">
              <button
                type="button"
                className="btn btn-outline"
                onClick={() => setShowDeleteFolder(false)}
                disabled={manageBusy}
              >
                取消
              </button>
              <button
                type="button"
                className="btn btn-danger"
                onClick={() => void submitDeleteFolder()}
                disabled={manageBusy}
              >
                {manageBusy ? '删除中…' : '删除歌单'}
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </div>
  )
}

function listeningState(
  playlist: Playlist | undefined,
  scanning: boolean,
  musicPath: string,
  onOpenSettings: () => void,
  onRefreshLibrary: () => void,
  onSelectPlaylist: (id: string) => void,
  isAITheme: boolean,
  onRefreshAI: () => void,
  refreshingAI: boolean,
) {
  if (scanning) {
    return (
      <>
        <h3>正在扫描音乐目录…</h3>
        <p>正在读取 {musicPath} 中的歌曲信息，稍等片刻。</p>
      </>
    )
  }
  if (playlist?.kind === 'folder' && playlist.id !== 'uncategorized') {
    if (isAITheme) {
      return (
        <>
          <h3>AI 推荐歌单「{playlist.name}」还没有歌曲</h3>
          <p>点击“刷新歌单”让 AI 立即推荐并下载歌曲到这个主题，也可以在 AI 推荐主题中启用定时刷新。</p>
          <button type="button" className="btn btn-primary" onClick={onRefreshAI} disabled={refreshingAI}>
            <IconRefresh size={16} className={refreshingAI ? 'spin' : undefined} />
            {refreshingAI ? '刷新中…' : '刷新歌单'}
          </button>
        </>
      )
    }
    return (
      <>
        <h3>「{playlist.name}」还是空的</h3>
        <p>可以到其他文件夹歌单中移动或复制歌曲到这里，或直接在该目录放入音频文件。</p>
        <button type="button" className="btn btn-primary" onClick={() => onSelectPlaylist('all')}>
          去全部歌曲看看
        </button>
      </>
    )
  }
  if (playlist?.id === 'favorites') {
    return (
      <>
        <h3>还没有收藏歌曲</h3>
        <p>在音乐库或在线搜歌里点一下心形图标，喜欢的歌就会出现在这里。</p>
        <button type="button" className="btn btn-primary" onClick={() => onSelectPlaylist('all')}>
          去音乐库逛逛
        </button>
      </>
    )
  }
  if (playlist && playlist.id !== 'all' && playlist.id !== 'recent') {
    return (
      <>
        <h3>这个歌单还是空的</h3>
        <p>把音频文件放进 {musicPath} 中对应的文件夹，然后重新扫描曲库。</p>
        <button type="button" className="btn btn-outline" onClick={onRefreshLibrary}>
          重新扫描
        </button>
      </>
    )
  }
  return (
    <>
      <h3>曲库还是空的</h3>
      <p>
        把 mp3、flac、m4a、wav 等音频放进 <code>{musicPath}</code>{' '}
        的文件夹里，子目录会自动成为一个歌单。
      </p>
      <div className="empty-actions">
        <button type="button" className="btn btn-primary" onClick={onRefreshLibrary}>
          重新扫描曲库
        </button>
        <button type="button" className="btn btn-outline" onClick={onOpenSettings}>
          查看系统设置
        </button>
      </div>
    </>
  )
}
