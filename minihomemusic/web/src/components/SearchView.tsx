import { useEffect, useRef, useState } from 'react'
import { api } from '../api'
import type { PlayerState, PluginInfo, Track } from '../types'
import { CoverArt } from './CoverArt'
import { IconDownload, IconHeart, IconHeartFilled, IconPlay, IconSearch } from '../icons'
import { artistOrFallback, cx, formatTime, hideMediaFileExtension } from '../utils'

interface SearchViewProps {
  player: PlayerState
  favoriteIds: Set<string>
  plugins: PluginInfo[]
  onPlayResults: (tracks: Track[], index: number) => void
  onToggleFavorite: (track: Track) => void
  onToast: (kind: 'success' | 'error' | 'info', text: string) => void
}

const suggestions = ['周杰伦 晴天', '陈奕迅 十年', '五月天 倔强', '孙燕姿 遇见', '毛不易 平凡的一天']
const SEARCH_PAGE_SIZE = 24

function providerLabel(track: Track): string {
  let label = (track.provider || '').trim()
  if (!label) {
    const source = (track.source || '').trim()
    if (source === 'netease') {
      label = '网易云'
    } else if (source.startsWith('plugin:')) {
      label = 'MusicFree 插件'
    } else {
      label = source
    }
  }
  if (label === '网易云' && track.plugin_id) {
    return `${label}（插件）`
  }
  return label
}

function resultSourceKey(track: Track): string {
  const pluginId = (track.plugin_id || '').trim()
  if (pluginId) return `plugin:${pluginId}`
  const source = (track.source || '').trim()
  if (source) return source
  return 'netease'
}

interface ResultSourceOption {
  key: string
  label: string
  count: number
  plugin: boolean
}

function collectResultSources(results: Track[]): ResultSourceOption[] {
  const byKey = new Map<string, ResultSourceOption>()
  for (const track of results) {
    const key = resultSourceKey(track)
    const existing = byKey.get(key)
    if (existing) {
      existing.count += 1
      continue
    }
    byKey.set(key, {
      key,
      label: providerLabel(track) || key,
      count: 1,
      plugin: Boolean(track.plugin_id) || key.startsWith('plugin:'),
    })
  }
  return Array.from(byKey.values())
}

export function SearchView({
  player,
  favoriteIds,
  plugins,
  onPlayResults,
  onToggleFavorite,
  onToast,
}: SearchViewProps) {
  const [query, setQuery] = useState('')
  const [submitted, setSubmitted] = useState('')
  const [source, setSource] = useState('all')
  const [searchedSource, setSearchedSource] = useState('all')
  const [resultSource, setResultSource] = useState('all')
  const [results, setResults] = useState<Track[]>([])
  const [warnings, setWarnings] = useState<string[]>([])
  const [loading, setLoading] = useState(false)
  const [pageLoading, setPageLoading] = useState(false)
  const [page, setPage] = useState(1)
  const [total, setTotal] = useState(0)
  const [hasMore, setHasMore] = useState(false)
  const [error, setError] = useState('')
  const [hasSearched, setHasSearched] = useState(false)
  const [downloadTrack, setDownloadTrack] = useState<Track | null>(null)
  const [downloadDir, setDownloadDir] = useState('在线搜歌')
  const [downloadDirs, setDownloadDirs] = useState<string[]>(['在线搜歌'])
  const [creatingDownloadDir, setCreatingDownloadDir] = useState(false)
  const [newDownloadDir, setNewDownloadDir] = useState('')
  const [downloading, setDownloading] = useState(false)
  const [downloadError, setDownloadError] = useState('')
  const requestIdRef = useRef(0)
  const enabledPlugins = plugins.filter((plugin) => plugin.enabled)
  const sourceOptions = enabledPlugins.length > 0
    ? [
        { value: 'all', label: '全部来源' },
        { value: 'netease', label: '网易云' },
        ...enabledPlugins.map((plugin) => {
          const name = (plugin.name || plugin.platform || plugin.id).trim()
          return {
            value: `plugin:${plugin.id}`,
            label: name === '网易云' ? `${name}（插件）` : name,
          }
        }),
      ]
    : [{ value: 'all', label: '网易云' }]
  const resultSources = collectResultSources(results)
  const selectedResultSource = resultSources.find((item) => item.key === resultSource)
  const filteredResults =
    resultSource !== 'all' && selectedResultSource
      ? results.filter((track) => resultSourceKey(track) === resultSource)
      : results
  const totalPages = total > 0 ? Math.max(1, Math.ceil(total / SEARCH_PAGE_SIZE)) : 0

  useEffect(() => {
    if (!sourceOptions.some((option) => option.value === source)) {
      setSource('all')
    }
  }, [plugins, source])

  const runSearch = async (raw: string) => {
    const term = raw.trim()
    if (!term) return
    const sourceKey = source
    const requestId = requestIdRef.current + 1
    requestIdRef.current = requestId
    setQuery(term)
    setSubmitted(term)
    setSearchedSource(sourceKey)
    setLoading(true)
    setPageLoading(false)
    setError('')
    setHasSearched(true)
    setResultSource('all')
    setPage(1)
    try {
      const response = await api.searchOnline(term, {
        limit: SEARCH_PAGE_SIZE,
        source: sourceKey,
        page: 1,
      })
      if (requestId !== requestIdRef.current) return
      setResults(response.results)
      setWarnings(response.warnings || [])
      setPage(response.page || 1)
      setTotal(response.total || 0)
      setHasMore(Boolean(response.has_more))
    } catch (err) {
      if (requestId !== requestIdRef.current) return
      setResults([])
      setWarnings([])
      setPage(1)
      setTotal(0)
      setHasMore(false)
      setError(err instanceof Error ? err.message : '搜索失败，请稍后再试')
    } finally {
      if (requestId === requestIdRef.current) setLoading(false)
    }
  }

  const goToPage = async (targetPage: number) => {
    if (loading || pageLoading || !submitted) return
    const nextPage = Math.max(1, Math.floor(targetPage))
    if (nextPage === page) return
    const requestId = requestIdRef.current + 1
    requestIdRef.current = requestId
    setPageLoading(true)
    setError('')
    try {
      const response = await api.searchOnline(submitted, {
        limit: SEARCH_PAGE_SIZE,
        source: searchedSource,
        page: nextPage,
      })
      if (requestId !== requestIdRef.current) return
      setResults(response.results)
      setWarnings(response.warnings || [])
      setPage(response.page || nextPage)
      setTotal(response.total || 0)
      setHasMore(Boolean(response.has_more))
      setResultSource('all')
    } catch (err) {
      if (requestId !== requestIdRef.current) return
      setError(err instanceof Error ? err.message : '加载该页失败，请稍后再试')
    } finally {
      if (requestId === requestIdRef.current) setPageLoading(false)
    }
  }

  const loadDownloadDirs = async () => {
    try {
      const response = await api.downloadDirs()
      const defaultDir = response.default_dir || '在线搜歌'
      const dirs = Array.from(new Set([defaultDir, ...(response.dirs || [])]))
      setDownloadDirs(dirs)
    } catch {
      setDownloadDirs(['在线搜歌'])
    }
  }

  const openDownload = (track: Track) => {
    setDownloadTrack(track)
    setDownloadDir('在线搜歌')
    setCreatingDownloadDir(false)
    setNewDownloadDir('')
    setDownloadError('')
    void loadDownloadDirs()
  }

  const submitDownload = async () => {
    if (!downloadTrack || downloading) return
    const targetDir = creatingDownloadDir ? newDownloadDir.trim() : downloadDir.trim()
    if (!targetDir) {
      setDownloadError('请填写新目录名称')
      return
    }
    setDownloading(true)
    setDownloadError('')
    try {
      const result = await api.downloadTrack(downloadTrack, targetDir)
      const location = hideMediaFileExtension([result.directory, result.filename].filter(Boolean).join('/'))
      setDownloadTrack(null)
      onToast('success', `已下载到「${location || result.filename}」`)
    } catch (err) {
      setDownloadError(err instanceof Error ? err.message : '下载失败')
    } finally {
      setDownloading(false)
    }
  }

  return (
    <div className="page search-page">
      <section className="search-hero">
        <p className="hero-kicker">
          在线音源 · 网易云{enabledPlugins.length > 0 ? ` + ${enabledPlugins.length} 个 MusicFree 插件` : ''}
        </p>
        <h1>想听什么？</h1>
        <p className="search-sub">
          输入歌名、歌手或一句歌词。点击结果即可在本机浏览器或小爱音箱上播放。
        </p>
        <form
          className="search-form"
          onSubmit={(event) => {
            event.preventDefault()
            void runSearch(query)
          }}
        >
          <div className="search-input-wrap">
            <IconSearch size={21} />
            <input
              type="search"
              value={query}
              onChange={(event) => setQuery(event.target.value)}
              placeholder="搜索歌曲、歌手，例如：晴天 周杰伦"
              aria-label="在线搜索歌曲"
              autoComplete="off"
            />
            {query ? (
              <button
                type="button"
                className="clear-input"
                aria-label="清空搜索"
                onClick={() => setQuery('')}
              >
                ×
              </button>
            ) : null}
          </div>
          <select
            className="source-select"
            value={source}
            onChange={(event) => setSource(event.target.value)}
            aria-label="在线音源"
            disabled={loading}
          >
            {sourceOptions.map((option) => (
              <option key={option.value} value={option.value}>
                {option.label}
              </option>
            ))}
          </select>
          <button type="submit" className="btn btn-primary search-submit" disabled={loading || !query.trim()}>
            {loading ? '搜索中…' : '搜索'}
          </button>
        </form>
        <div className="search-suggestions" aria-label="搜索建议">
          <span>试试</span>
          {suggestions.map((item) => (
            <button
              key={item}
              type="button"
              className="suggestion-chip"
              onClick={() => void runSearch(item)}
              disabled={loading}
            >
              {item}
            </button>
          ))}
        </div>
      </section>

      {error ? (
        <div className="banner banner-error" role="alert">
          <span>{error}</span>
          <button type="button" className="text-link" onClick={() => void runSearch(submitted || query)}>
            重试
          </button>
        </div>
      ) : null}

      {warnings.length > 0 ? (
        <div className="banner banner-warning" role="status">
          <span>部分来源搜索失败：{warnings.join('；')}</span>
        </div>
      ) : null}

      {loading ? (
        <div className="track-table is-loading" aria-label="正在搜索">
          {Array.from({ length: 6 }).map((_, index) => (
            <div className="track-skeleton" key={index}>
              <span className="skeleton skeleton-square" />
              <span className="skeleton skeleton-line" style={{ width: `${34 + (index % 4) * 11}%` }} />
              <span className="skeleton skeleton-line short" />
            </div>
          ))}
        </div>
      ) : hasSearched && results.length > 0 ? (
        <>
          <div className="results-head">
            <div>
              <h2>“{submitted}” 的搜索结果</h2>
              <p>
                {resultSource !== 'all' && selectedResultSource
                  ? `来源「${selectedResultSource.label}」：${filteredResults.length} / ${results.length} 首`
                  : `本页 ${results.length} 首`}
                {' · '}第 {page} 页{total > 0 ? ` · 共 ${total} 首` : ''}
                {' · '}部分版权受限歌曲可能无法播放
              </p>
            </div>
            <button
              type="button"
              className="btn btn-primary"
              onClick={() => onPlayResults(filteredResults, 0)}
              disabled={filteredResults.length === 0 || pageLoading}
            >
              <IconPlay size={16} />
              播放全部
            </button>
          </div>
          <div className="result-source-filter" role="group" aria-label="按来源过滤搜索结果">
            <span className="result-source-filter-label">来源</span>
            <button
              type="button"
              className={cx('result-source-chip', resultSource === 'all' && 'is-active')}
              aria-pressed={resultSource === 'all'}
              onClick={() => setResultSource('all')}
            >
              全部
              <span>{results.length}</span>
            </button>
            {resultSources.map((item) => (
              <button
                key={item.key}
                type="button"
                className={cx(
                  'result-source-chip',
                  resultSource === item.key && 'is-active',
                  item.plugin && 'is-plugin',
                )}
                aria-pressed={resultSource === item.key}
                title={`只看来自「${item.label}」的结果`}
                onClick={() => setResultSource(item.key)}
              >
                {item.label}
                <span>{item.count}</span>
              </button>
            ))}
          </div>
          <div
            className={cx('track-table online-results', pageLoading && 'is-refreshing')}
            role="table"
            aria-label="在线搜索结果"
            aria-busy={pageLoading}
          >
            <div className="track-head" role="row">
              <span role="columnheader">#</span>
              <span role="columnheader">歌曲</span>
              <span role="columnheader">专辑</span>
              <span role="columnheader">时长</span>
              <span role="columnheader" aria-label="操作" />
            </div>
            {filteredResults.map((track, index) => {
              const active = player.track?.id === track.id
              const isFavorite = favoriteIds.has(track.id)
              const sourceLabel = providerLabel(track)
              return (
                <div
                  key={track.id}
                  role="row"
                  tabIndex={0}
                  className={cx('track-row', active && 'is-active', active && player.playing && 'is-playing')}
                  onClick={() => onPlayResults(filteredResults, index)}
                  onKeyDown={(event) => {
                    if (event.key === 'Enter' || event.key === ' ') {
                      event.preventDefault()
                      onPlayResults(filteredResults, index)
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
                        {sourceLabel ? (
                          <span
                            className={cx('track-source-badge', track.plugin_id && 'is-plugin')}
                            title={`来源：${sourceLabel}`}
                          >
                            来源：{sourceLabel}
                          </span>
                        ) : null}
                      </span>
                      <span className="track-artist">
                        {artistOrFallback(track)}
                      </span>
                    </span>
                  </span>
                  <span className="track-album">{track.album || '—'}</span>
                  <span className="track-time">{track.duration > 0 ? formatTime(track.duration) : '--:--'}</span>
                  <span className="track-actions">
                    <button
                      type="button"
                      className="icon-btn track-download"
                      aria-label={`下载 ${track.title}`}
                      title="下载到指定目录"
                      onClick={(event) => {
                        event.stopPropagation()
                        openDownload(track)
                      }}
                      onKeyDown={(event) => event.stopPropagation()}
                    >
                      <IconDownload size={18} />
                    </button>
                    <button
                      type="button"
                      className={cx('icon-btn track-fav', isFavorite && 'is-liked')}
                      aria-label={isFavorite ? '取消收藏' : '加入收藏'}
                      aria-pressed={isFavorite}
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
          <div className="search-pagination" role="navigation" aria-label="搜索结果分页">
            <span className="search-pagination-info">
              {pageLoading
                ? '正在加载该页…'
                : `第 ${page} 页${totalPages > 0 ? ` / 共 ${totalPages} 页` : ''} · 本页 ${results.length} 首`}
            </span>
            <div className="search-pagination-actions">
              <button
                type="button"
                className="btn btn-outline"
                onClick={() => void goToPage(page - 1)}
                disabled={loading || pageLoading || page <= 1}
              >
                上一页
              </button>
              <button
                type="button"
                className="btn btn-outline"
                onClick={() => void goToPage(page + 1)}
                disabled={loading || pageLoading || !hasMore}
              >
                下一页
              </button>
            </div>
          </div>
        </>
      ) : hasSearched && !error ? (
        <div className="empty-state is-compact">
          <div className="empty-art small" aria-hidden="true">
            <span className="empty-disc" />
          </div>
          <h3>没有找到“{submitted}”</h3>
          <p>换一个关键词试试，比如只搜歌名，或加上歌手名。</p>
        </div>
      ) : !hasSearched ? (
        <div className="search-idle">
          <div className="idle-card">
            <span className="idle-number">01</span>
            <h3>在线搜歌</h3>
            <p>内置网易云搜索，也可在设置中安装 MusicFree 插件扩展更多音源。搜索结果可直接播放或收藏。</p>
          </div>
          <div className="idle-card">
            <span className="idle-number">02</span>
            <h3>两个输出</h3>
            <p>默认在当前浏览器播放，也可以在右上角切换到已连接的小爱音箱。</p>
          </div>
          <div className="idle-card">
            <span className="idle-number">03</span>
            <h3>统一队列</h3>
            <p>本地歌曲和在线歌曲共用同一个播放队列，切歌、随机与循环都能正常衔接。</p>
          </div>
        </div>
      ) : null}

      {downloadTrack ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            if (!downloading) setDownloadTrack(null)
          }}
        >
          <div
            className="modal-card download-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="download-track-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="download-track-title">下载歌曲</h3>
            <p className="download-track-name">
              {downloadTrack.title}
              {downloadTrack.artist ? ` - ${downloadTrack.artist}` : ''}
            </p>
            <form
              className="download-form"
              onSubmit={(event) => {
                event.preventDefault()
                void submitDownload()
              }}
            >
              <label className="field">
                <span>保存目录</span>
                <select
                  value={creatingDownloadDir ? '__new__' : downloadDir}
                  onChange={(event) => {
                    const value = event.target.value
                    if (value === '__new__') {
                      setCreatingDownloadDir(true)
                      setNewDownloadDir('')
                    } else {
                      setCreatingDownloadDir(false)
                      setDownloadDir(value)
                    }
                  }}
                  disabled={downloading}
                  autoFocus
                >
                  {downloadDirs.map((dir) => (
                    <option key={dir} value={dir}>
                      {dir}
                    </option>
                  ))}
                  <option value="__new__">＋ 新建目录…</option>
                </select>
                <small>
                  默认选择“在线搜歌”；可以从已有目录中选择，也可以新建目录（相对于音乐目录，例如“华语”或“在线搜歌/华语”）。下载完成后会自动加入曲库。
                </small>
              </label>
              {creatingDownloadDir ? (
                <label className="field download-new-dir">
                  <span>新目录名称</span>
                  <input
                    type="text"
                    value={newDownloadDir}
                    onChange={(event) => setNewDownloadDir(event.target.value)}
                    placeholder="例如：华语 或 在线搜歌/华语"
                    disabled={downloading}
                    spellCheck={false}
                    autoFocus
                  />
                  <small>文件夹不存在时会自动创建；这里只需填写音乐文件夹内的子文件夹名称。</small>
                </label>
              ) : null}
              {downloadError ? (
                <p className="field-error" role="alert">
                  {downloadError}
                </p>
              ) : null}
              <div className="modal-actions">
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={() => setDownloadTrack(null)}
                  disabled={downloading}
                >
                  取消
                </button>
                <button
                  type="submit"
                  className="btn btn-primary"
                  disabled={
                    downloading ||
                    (creatingDownloadDir ? !newDownloadDir.trim() : !downloadDir.trim())
                  }
                >
                  {downloading ? '下载中…' : '开始下载'}
                </button>
              </div>
            </form>
          </div>
        </div>
      ) : null}
    </div>
  )
}
