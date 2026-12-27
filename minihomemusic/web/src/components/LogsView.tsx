import { useEffect, useRef, useState } from 'react'
import { api, type AuditLogQuery } from '../api'
import type {
  AuditArchiveInfo,
  AuditArchivedLogEntry,
  AuditLogEntry,
  Settings,
  SettingsEnvelope,
} from '../types'
import { formatBytes } from '../utils'
import { IconLog, IconRefresh } from '../icons'

const PAGE_SIZE = 50

const TYPE_LABELS: Record<string, string> = {
  auth: '登录/账号',
  playback: '音乐播放',
  voice: '语音指令',
  settings: '系统设置',
  plugin: '插件管理',
  system: '系统操作',
}

const STATUS_LABELS: Record<string, string> = {
  success: '成功',
  failure: '失败',
  info: '提示',
  unmatched: '未匹配',
}

function typeLabel(type: string): string {
  return TYPE_LABELS[type] || type || '其他'
}

function typeClass(type: string): string {
  return type in TYPE_LABELS ? type : 'system'
}

function statusLabel(status: string): string {
  return STATUS_LABELS[status] || status || '提示'
}

function statusClass(status: string): string {
  return status in STATUS_LABELS ? status : 'info'
}

function formatLogTime(raw: string): string {
  if (!raw) return '—'
  const date = new Date(raw)
  if (Number.isNaN(date.getTime())) return raw
  const pad = (value: number) => String(value).padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${pad(
    date.getHours(),
  )}:${pad(date.getMinutes())}:${pad(date.getSeconds())}`
}

interface LogEntryCardProps {
  entry: AuditLogEntry | AuditArchivedLogEntry
  archiveId?: string
}

function LogEntryCard({ entry, archiveId }: LogEntryCardProps) {
  const hasMeta = Boolean(entry.meta && Object.keys(entry.meta).length > 0)
  return (
    <article className="logs-entry">
      <div className="logs-entry-head">
        <time className="logs-time" dateTime={entry.time}>
          {formatLogTime(entry.time)}
        </time>
        <div className="logs-badges">
          <span className={`logs-type is-${typeClass(entry.type)}`}>{typeLabel(entry.type)}</span>
          <span className={`logs-status is-${statusClass(entry.status)}`}>
            {statusLabel(entry.status)}
          </span>
        </div>
      </div>
      <p className="logs-message">{entry.message}</p>
      <div className="logs-meta-line">
        <span className="logs-action">动作：{entry.action || '—'}</span>
        {entry.actor ? <span>操作者：{entry.actor}</span> : null}
        {entry.ip ? <span>IP：{entry.ip}</span> : null}
        {archiveId ? <span className="logs-archive-tag">归档：{archiveId}</span> : null}
      </div>
      {hasMeta ? (
        <details className="logs-meta">
          <summary>详细信息</summary>
          <pre>{JSON.stringify(entry.meta, null, 2)}</pre>
        </details>
      ) : null}
    </article>
  )
}

export type LogsTab = 'current' | 'archive'

interface LogsViewProps {
  settings: Settings
  tab: LogsTab
  onTabChange: (tab: LogsTab) => void
  onSettingsSaved: (envelope: SettingsEnvelope) => void
  onToast: (kind: 'success' | 'error' | 'info', text: string) => void
}

export function LogsView({
  settings,
  tab,
  onTabChange,
  onSettingsSaved,
  onToast,
}: LogsViewProps) {
  const [typeFilter, setTypeFilter] = useState('')
  const [statusFilter, setStatusFilter] = useState('')
  const [fromDate, setFromDate] = useState('')
  const [toDate, setToDate] = useState('')
  const [keyword, setKeyword] = useState('')
  const [debouncedKeyword, setDebouncedKeyword] = useState('')
  const [offset, setOffset] = useState(0)
  const [entries, setEntries] = useState<AuditLogEntry[]>([])
  const [total, setTotal] = useState(0)
  const [limit, setLimit] = useState(PAGE_SIZE)
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const [reloadKey, setReloadKey] = useState(0)
  const requestIdRef = useRef(0)

  const [rawLinkBusy, setRawLinkBusy] = useState<'' | 'view' | 'download'>('')
  const [rawLinkExpiresAt, setRawLinkExpiresAt] = useState('')

  const [archiving, setArchiving] = useState(false)
  const [archives, setArchives] = useState<AuditArchiveInfo[]>([])
  const [archivesLoading, setArchivesLoading] = useState(true)
  const [archivesError, setArchivesError] = useState('')
  const [archiveReloadKey, setArchiveReloadKey] = useState(0)

  const [archiveEnabled, setArchiveEnabled] = useState(settings.log_archive_enabled !== false)
  const [archiveInterval, setArchiveInterval] = useState(
    String(settings.log_archive_interval_days || 7),
  )
  const [archiveSettingsSaving, setArchiveSettingsSaving] = useState(false)

  const [archiveIdFilter, setArchiveIdFilter] = useState('')
  const [archiveTypeFilter, setArchiveTypeFilter] = useState('')
  const [archiveStatusFilter, setArchiveStatusFilter] = useState('')
  const [archiveFromDate, setArchiveFromDate] = useState('')
  const [archiveToDate, setArchiveToDate] = useState('')
  const [archiveKeyword, setArchiveKeyword] = useState('')
  const [archiveDebouncedKeyword, setArchiveDebouncedKeyword] = useState('')
  const [archiveOffset, setArchiveOffset] = useState(0)
  const [archiveEntries, setArchiveEntries] = useState<AuditArchivedLogEntry[]>([])
  const [archiveTotal, setArchiveTotal] = useState(0)
  const [archiveLimit, setArchiveLimit] = useState(PAGE_SIZE)
  const [archiveQueryLoading, setArchiveQueryLoading] = useState(false)
  const [archiveQueryError, setArchiveQueryError] = useState('')
  const archiveRequestIdRef = useRef(0)

  useEffect(() => {
    setArchiveEnabled(settings.log_archive_enabled !== false)
    setArchiveInterval(String(settings.log_archive_interval_days || 7))
  }, [settings.log_archive_enabled, settings.log_archive_interval_days])

  useEffect(() => {
    const timer = window.setTimeout(() => {
      setDebouncedKeyword(keyword.trim())
      setOffset(0)
    }, 300)
    return () => window.clearTimeout(timer)
  }, [keyword])

  useEffect(() => {
    const requestId = requestIdRef.current + 1
    requestIdRef.current = requestId
    setLoading(true)
    setError('')
    const params: AuditLogQuery = { limit, offset }
    if (typeFilter) params.type = typeFilter
    if (statusFilter) params.status = statusFilter
    if (fromDate) params.from = fromDate
    if (toDate) params.to = toDate
    if (debouncedKeyword) params.q = debouncedKeyword
    api
      .auditLogs(params)
      .then((response) => {
        if (requestId !== requestIdRef.current) return
        setEntries(response.entries || [])
        setTotal(response.total || 0)
        if (response.limit > 0) setLimit(response.limit)
        setLoading(false)
      })
      .catch((err) => {
        if (requestId !== requestIdRef.current) return
        setError(err instanceof Error ? err.message : '加载系统日志失败，请稍后再试')
        setLoading(false)
      })
  }, [typeFilter, statusFilter, fromDate, toDate, debouncedKeyword, offset, reloadKey])

  useEffect(() => {
    let alive = true
    setArchivesLoading(true)
    setArchivesError('')
    api
      .auditArchives()
      .then((response) => {
        if (!alive) return
        setArchives(response.archives || [])
        setArchivesLoading(false)
      })
      .catch((err) => {
        if (!alive) return
        setArchivesError(err instanceof Error ? err.message : '加载归档日志失败，请稍后再试')
        setArchivesLoading(false)
      })
    return () => {
      alive = false
    }
  }, [archiveReloadKey])

  useEffect(() => {
    const timer = window.setTimeout(() => {
      setArchiveDebouncedKeyword(archiveKeyword.trim())
      setArchiveOffset(0)
    }, 300)
    return () => window.clearTimeout(timer)
  }, [archiveKeyword])

  useEffect(() => {
    const requestId = archiveRequestIdRef.current + 1
    archiveRequestIdRef.current = requestId
    setArchiveQueryLoading(true)
    setArchiveQueryError('')
    api
      .auditArchiveLogs({
        archive_id: archiveIdFilter || undefined,
        type: archiveTypeFilter || undefined,
        status: archiveStatusFilter || undefined,
        from: archiveFromDate || undefined,
        to: archiveToDate || undefined,
        q: archiveDebouncedKeyword || undefined,
        limit: archiveLimit,
        offset: archiveOffset,
      })
      .then((response) => {
        if (requestId !== archiveRequestIdRef.current) return
        setArchiveEntries(response.entries || [])
        setArchiveTotal(response.total || 0)
        if (response.limit > 0) setArchiveLimit(response.limit)
        setArchiveQueryLoading(false)
      })
      .catch((err) => {
        if (requestId !== archiveRequestIdRef.current) return
        setArchiveQueryError(err instanceof Error ? err.message : '检索归档日志失败，请稍后再试')
        setArchiveQueryLoading(false)
      })
  }, [
    archiveIdFilter,
    archiveTypeFilter,
    archiveStatusFilter,
    archiveFromDate,
    archiveToDate,
    archiveDebouncedKeyword,
    archiveOffset,
    archiveLimit,
    archiveReloadKey,
  ])

  const resetFilters = () => {
    setTypeFilter('')
    setStatusFilter('')
    setFromDate('')
    setToDate('')
    setKeyword('')
    setDebouncedKeyword('')
    setOffset(0)
  }

  const hasActiveFilters = Boolean(
    typeFilter || statusFilter || fromDate || toDate || keyword.trim() || debouncedKeyword,
  )

  const resetArchiveFilters = () => {
    setArchiveIdFilter('')
    setArchiveTypeFilter('')
    setArchiveStatusFilter('')
    setArchiveFromDate('')
    setArchiveToDate('')
    setArchiveKeyword('')
    setArchiveDebouncedKeyword('')
    setArchiveOffset(0)
  }

  const hasActiveArchiveFilters = Boolean(
    archiveIdFilter ||
      archiveTypeFilter ||
      archiveStatusFilter ||
      archiveFromDate ||
      archiveToDate ||
      archiveKeyword.trim() ||
      archiveDebouncedKeyword,
  )

  const refreshLogs = () => {
    if (loading) return
    setOffset(0)
    setReloadKey((value) => value + 1)
  }

  const openRawLog = async (action: 'view' | 'download') => {
    if (rawLinkBusy) return
    setRawLinkBusy(action)
    let popup: Window | null = null
    if (action === 'view') {
      popup = window.open('', '_blank')
    }
    try {
      const link = await api.rawLogLink(action)
      setRawLinkExpiresAt(link.expires_at)
      if (action === 'view') {
        if (popup) {
          popup.opener = null
          popup.location.href = link.url
        } else {
          window.location.href = link.url
        }
      } else {
        const anchor = document.createElement('a')
        anchor.href = link.url
        anchor.download = 'minihomemusic.log'
        anchor.style.display = 'none'
        document.body.appendChild(anchor)
        anchor.click()
        anchor.remove()
      }
      onToast('info', `日志链接已生成，${Math.round(link.ttl_seconds / 60)} 分钟内有效`)
    } catch (err) {
      if (popup) popup.close()
      onToast('error', err instanceof Error ? err.message : '生成日志链接失败')
    } finally {
      setRawLinkBusy('')
    }
  }

  const archiveCurrentLogs = async () => {
    if (archiving) return
    const confirmed = window.confirm(
      '确定将当前全部系统日志归档吗？归档完成后当前日志列表会清空，可在归档日志中检索和下载。',
    )
    if (!confirmed) return
    setArchiving(true)
    try {
      const result = await api.archiveAuditLogs()
      onToast('success', `已归档 ${result.archived} 条日志，当前日志列表已清空`)
      setOffset(0)
      setReloadKey((value) => value + 1)
      setArchiveReloadKey((value) => value + 1)
      setArchiveOffset(0)
    } catch (err) {
      onToast('error', err instanceof Error ? err.message : '归档日志失败')
    } finally {
      setArchiving(false)
    }
  }

  const archiveSettingsDirty =
    archiveEnabled !== (settings.log_archive_enabled !== false) ||
    archiveInterval.trim() !== String(settings.log_archive_interval_days || 7)

  const saveArchiveSettings = async () => {
    if (archiveSettingsSaving) return
    const days = Number(archiveInterval)
    if (!Number.isInteger(days) || days < 1 || days > 365) {
      onToast('error', '归档周期请输入 1-365 之间的整数天数')
      return
    }
    setArchiveSettingsSaving(true)
    try {
      const envelope = await api.updateSettings({
        log_archive_enabled: archiveEnabled,
        log_archive_interval_days: days,
      })
      onSettingsSaved(envelope)
      onToast(
        'success',
        archiveEnabled ? `归档设置已保存：每 ${days} 天自动归档一次` : '归档设置已保存：已关闭定时归档',
      )
    } catch (err) {
      onToast('error', err instanceof Error ? err.message : '保存归档设置失败')
    } finally {
      setArchiveSettingsSaving(false)
    }
  }

  const pageSize = limit > 0 ? limit : PAGE_SIZE
  const totalPages = Math.max(1, Math.ceil(total / pageSize))
  const currentPage = Math.floor(offset / pageSize) + 1
  const canPrev = offset > 0
  const canNext = offset + pageSize < total
  const filterParams: Omit<AuditLogQuery, 'limit' | 'offset'> = {
    type: typeFilter || undefined,
    status: statusFilter || undefined,
    from: fromDate || undefined,
    to: toDate || undefined,
    q: keyword.trim() || undefined,
  }

  const archivePageSize = archiveLimit > 0 ? archiveLimit : PAGE_SIZE
  const archiveTotalPages = Math.max(1, Math.ceil(archiveTotal / archivePageSize))
  const archiveCurrentPage = Math.floor(archiveOffset / archivePageSize) + 1
  const archiveCanPrev = archiveOffset > 0
  const archiveCanNext = archiveOffset + archivePageSize < archiveTotal
  const lastArchiveAt =
    archives[0]?.created_at || settings.log_archive_last_run || ''

  return (
    <div className="page logs-page">
      <section className="logs-hero">
        <div className="logs-hero-copy">
          <p className="hero-kicker">
            <IconLog size={16} />
            操作审计
          </p>
          <h1>系统日志</h1>
          <p>
            查看登录与账号安全、音乐播放、语音指令执行、系统设置修改和插件操作记录；支持按类型、日期和关键字过滤，并可导出
            CSV/JSON。日志可手动归档或按周期自动归档，归档后可继续检索与下载；原始诊断日志链接自点击生成起 15
            分钟内有效。
          </p>
        </div>
      </section>

      <div className="logs-tabs" role="tablist" aria-label="日志视图">
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'current'}
          className={`logs-tab${tab === 'current' ? ' is-active' : ''}`}
          onClick={() => onTabChange('current')}
        >
          当前日志
        </button>
        <button
          type="button"
          role="tab"
          aria-selected={tab === 'archive'}
          className={`logs-tab${tab === 'archive' ? ' is-active' : ''}`}
          onClick={() => onTabChange('archive')}
        >
          归档日志
          {archives.length > 0 ? <span className="logs-tab-count">{archives.length}</span> : null}
        </button>
      </div>

      {tab === 'current' ? (
        <>
      <section className="logs-filters" aria-label="日志筛选">
        <div className="logs-filter-grid">
          <label className="field logs-field">
            <span>类型</span>
            <select
              value={typeFilter}
              onChange={(event) => {
                setTypeFilter(event.target.value)
                setOffset(0)
              }}
            >
              <option value="">全部类型</option>
              <option value="auth">登录与账号</option>
              <option value="playback">音乐播放</option>
              <option value="voice">语音指令</option>
              <option value="settings">系统设置</option>
              <option value="plugin">插件管理</option>
              <option value="system">系统操作</option>
            </select>
          </label>
          <label className="field logs-field">
            <span>状态</span>
            <select
              value={statusFilter}
              onChange={(event) => {
                setStatusFilter(event.target.value)
                setOffset(0)
              }}
            >
              <option value="">全部状态</option>
              <option value="success">成功</option>
              <option value="failure">失败</option>
              <option value="info">提示</option>
              <option value="unmatched">未匹配</option>
            </select>
          </label>
          <label className="field logs-field">
            <span>开始日期</span>
            <input
              type="date"
              value={fromDate}
              max={toDate || undefined}
              onChange={(event) => {
                setFromDate(event.target.value)
                setOffset(0)
              }}
            />
          </label>
          <label className="field logs-field">
            <span>结束日期</span>
            <input
              type="date"
              value={toDate}
              min={fromDate || undefined}
              onChange={(event) => {
                setToDate(event.target.value)
                setOffset(0)
              }}
            />
          </label>
          <label className="field logs-field logs-field-keyword">
            <span>关键字</span>
            <input
              type="search"
              value={keyword}
              placeholder="搜索消息、歌曲、指令、设置项或 IP…"
              onChange={(event) => {
                setKeyword(event.target.value)
                setOffset(0)
              }}
            />
          </label>
          <div className="logs-filter-reset">
            <button
              type="button"
              className="btn btn-ghost"
              onClick={resetFilters}
              disabled={!hasActiveFilters}
            >
              重置
            </button>
          </div>
        </div>
        <div className="logs-secondary-actions">
          <a
            className="btn btn-outline"
            href={api.auditExportUrl(filterParams, 'csv')}
            download
          >
            导出 CSV
          </a>
          <a
            className="btn btn-outline"
            href={api.auditExportUrl(filterParams, 'json')}
            download
          >
            导出 JSON
          </a>
          <span className="logs-raw-links">
            <button
              type="button"
              className="text-link logs-raw-link-btn"
              onClick={() => void openRawLog('view')}
              disabled={rawLinkBusy !== ''}
            >
              {rawLinkBusy === 'view' ? '生成链接中…' : '原始诊断日志'}
            </button>
            <button
              type="button"
              className="text-link logs-raw-link-btn"
              onClick={() => void openRawLog('download')}
              disabled={rawLinkBusy !== ''}
            >
              {rawLinkBusy === 'download' ? '生成链接中…' : '下载原始日志'}
            </button>
          </span>
        </div>
        <p className="logs-raw-hint">
          原始诊断日志链接从点击开始 15 分钟内有效，过期后需要重新点击生成新链接。
          {rawLinkExpiresAt ? `最近生成的链接有效期至 ${formatLogTime(rawLinkExpiresAt)}。` : ''}
        </p>
      </section>

      {error ? (
        <div className="banner banner-error" role="alert" aria-live="assertive">
          <span>{error}</span>
          <button
            type="button"
            className="text-link"
            onClick={() => setReloadKey((value) => value + 1)}
          >
            重试
          </button>
        </div>
      ) : null}

      <div className="logs-summary" aria-live="polite">
        <span>
          共 {total} 条记录，当前显示 {entries.length} 条
        </span>
        <div className="logs-summary-actions">
          {loading ? <span className="logs-loading">加载中…</span> : null}
          <button
            type="button"
            className="btn btn-outline logs-refresh-btn"
            onClick={refreshLogs}
            disabled={loading}
            title="刷新当前筛选条件下的日志"
          >
            <IconRefresh size={14} className={loading ? 'spin' : undefined} />
            {loading ? '刷新中…' : '刷新日志'}
          </button>
        </div>
      </div>

      {loading && entries.length === 0 ? (
        <div className="logs-loading-card" role="status">
          加载中…
        </div>
      ) : null}

      {!loading && !error && entries.length === 0 ? (
        <div className="empty-state is-compact logs-empty">
          <IconLog size={30} />
          <h3>{hasActiveFilters ? '没有符合条件的日志' : '暂无系统日志'}</h3>
          <p>
            {hasActiveFilters
              ? '试试调整筛选条件，或清空关键字后重新查看。'
              : '执行登录、播放、语音指令或修改设置后，操作记录会显示在这里。'}
          </p>
          {hasActiveFilters ? (
            <div className="empty-actions">
              <button type="button" className="btn btn-outline" onClick={resetFilters}>
                清空筛选条件
              </button>
            </div>
          ) : null}
        </div>
      ) : null}

      {entries.length > 0 ? (
        <div className="logs-list">
          {entries.map((entry) => (
            <LogEntryCard key={entry.id} entry={entry} />
          ))}
        </div>
      ) : null}

      {total > 0 ? (
        <div className="logs-pagination">
          <span>
            共 {total} 条 · 第 {currentPage} / {totalPages} 页
          </span>
          <div className="logs-pagination-actions">
            <button
              type="button"
              className="btn btn-outline"
              onClick={() => setOffset(Math.max(0, offset - pageSize))}
              disabled={!canPrev || loading}
            >
              上一页
            </button>
            <button
              type="button"
              className="btn btn-outline"
              onClick={() => setOffset(offset + pageSize)}
              disabled={!canNext || loading}
            >
              下一页
            </button>
          </div>
        </div>
      ) : null}
        </>
      ) : null}

      {tab === 'archive' ? (
      <section className="logs-archive-panel" aria-label="日志归档">
        <div className="logs-archive-head">
          <div>
            <h2>日志归档</h2>
            <p>
              归档会把当前全部日志保存为独立归档文件并清空当前日志列表；可按周期自动归档，归档后可下载 JSONL / CSV /
              JSON 并继续检索。
            </p>
          </div>
          <button
            type="button"
            className="btn btn-primary"
            onClick={() => void archiveCurrentLogs()}
            disabled={archiving || loading}
          >
            {archiving ? '归档中…' : '归档当前日志'}
          </button>
        </div>

        <div className="logs-archive-settings">
          <label className="toggle-field logs-archive-toggle">
            <input
              type="checkbox"
              checked={archiveEnabled}
              onChange={(event) => setArchiveEnabled(event.target.checked)}
            />
            <span>
              <strong>启用定时归档</strong>
              <small>按设定周期自动归档当前日志并清空当前列表。</small>
            </span>
          </label>
          <label className="field logs-archive-interval-field">
            <span>归档周期（天）</span>
            <input
              type="number"
              min={1}
              max={365}
              step={1}
              value={archiveInterval}
              onChange={(event) => setArchiveInterval(event.target.value)}
              disabled={!archiveEnabled || archiveSettingsSaving}
            />
          </label>
          <button
            type="button"
            className="btn btn-outline"
            onClick={() => void saveArchiveSettings()}
            disabled={!archiveSettingsDirty || archiveSettingsSaving}
          >
            {archiveSettingsSaving ? '保存中…' : '保存归档设置'}
          </button>
          <span className="logs-archive-last">
            最近归档：{lastArchiveAt ? formatLogTime(lastArchiveAt) : '暂无'}
            {archiveEnabled ? ` · 每 ${settings.log_archive_interval_days || 7} 天自动归档` : ' · 定时归档已关闭'}
          </span>
        </div>

        <div className="logs-archive-block">
          <div className="logs-archive-block-head">
            <h3>检索归档日志</h3>
            <span className="logs-archive-query-summary">
              {archiveQueryLoading
                ? '检索中…'
                : `共匹配 ${archiveTotal} 条归档记录，当前显示 ${archiveEntries.length} 条`}
            </span>
          </div>
          <div className="logs-archive-filter-grid">
            <label className="field logs-field">
              <span>归档批次</span>
              <select
                value={archiveIdFilter}
                onChange={(event) => {
                  setArchiveIdFilter(event.target.value)
                  setArchiveOffset(0)
                }}
              >
                <option value="">全部归档</option>
                {archives.map((archive) => (
                  <option key={archive.id} value={archive.id}>
                    {archive.id}（{archive.entry_count} 条）
                  </option>
                ))}
              </select>
            </label>
            <label className="field logs-field">
              <span>类型</span>
              <select
                value={archiveTypeFilter}
                onChange={(event) => {
                  setArchiveTypeFilter(event.target.value)
                  setArchiveOffset(0)
                }}
              >
                <option value="">全部类型</option>
                <option value="auth">登录与账号</option>
                <option value="playback">音乐播放</option>
                <option value="voice">语音指令</option>
                <option value="settings">系统设置</option>
                <option value="plugin">插件管理</option>
                <option value="system">系统操作</option>
              </select>
            </label>
            <label className="field logs-field">
              <span>状态</span>
              <select
                value={archiveStatusFilter}
                onChange={(event) => {
                  setArchiveStatusFilter(event.target.value)
                  setArchiveOffset(0)
                }}
              >
                <option value="">全部状态</option>
                <option value="success">成功</option>
                <option value="failure">失败</option>
                <option value="info">提示</option>
                <option value="unmatched">未匹配</option>
              </select>
            </label>
            <label className="field logs-field">
              <span>开始日期</span>
              <input
                type="date"
                value={archiveFromDate}
                max={archiveToDate || undefined}
                onChange={(event) => {
                  setArchiveFromDate(event.target.value)
                  setArchiveOffset(0)
                }}
              />
            </label>
            <label className="field logs-field">
              <span>结束日期</span>
              <input
                type="date"
                value={archiveToDate}
                min={archiveFromDate || undefined}
                onChange={(event) => {
                  setArchiveToDate(event.target.value)
                  setArchiveOffset(0)
                }}
              />
            </label>
            <label className="field logs-field logs-field-keyword">
              <span>关键字</span>
              <input
                type="search"
                value={archiveKeyword}
                placeholder="搜索归档中的消息、歌曲、指令、设置项或 IP…"
                onChange={(event) => setArchiveKeyword(event.target.value)}
              />
            </label>
            <div className="logs-filter-reset">
              <button
                type="button"
                className="btn btn-ghost"
                onClick={resetArchiveFilters}
                disabled={!hasActiveArchiveFilters}
              >
                重置
              </button>
            </div>
          </div>
          {archiveQueryError ? (
            <div className="banner banner-error" role="alert">
              <span>{archiveQueryError}</span>
            </div>
          ) : null}
          {!archiveQueryError && !archiveQueryLoading && archiveEntries.length === 0 ? (
            <p className="field-hint logs-archive-empty">
              {hasActiveArchiveFilters
                ? '没有符合条件的归档日志，试试调整筛选条件。'
                : archives.length === 0
                  ? '归档当前日志后即可在这里检索。'
                  : '归档日志中没有记录。'}
            </p>
          ) : null}
          {archiveEntries.length > 0 ? (
            <div className="logs-list logs-archive-results">
              {archiveEntries.map((entry) => (
                <LogEntryCard
                  key={`${entry.archive_id}-${entry.id}`}
                  entry={entry}
                  archiveId={entry.archive_id}
                />
              ))}
            </div>
          ) : null}
          {archiveTotal > 0 ? (
            <div className="logs-pagination">
              <span>
                共 {archiveTotal} 条 · 第 {archiveCurrentPage} / {archiveTotalPages} 页
              </span>
              <div className="logs-pagination-actions">
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={() => setArchiveOffset(Math.max(0, archiveOffset - archivePageSize))}
                  disabled={!archiveCanPrev || archiveQueryLoading}
                >
                  上一页
                </button>
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={() => setArchiveOffset(archiveOffset + archivePageSize)}
                  disabled={!archiveCanNext || archiveQueryLoading}
                >
                  下一页
                </button>
              </div>
            </div>
          ) : null}
        </div>
        <div className="logs-archive-block">
          <div className="logs-archive-block-head">
            <h3>归档记录</h3>
            <button
              type="button"
              className="btn btn-ghost logs-refresh-btn"
              onClick={() => setArchiveReloadKey((value) => value + 1)}
              disabled={archivesLoading}
            >
              <IconRefresh size={14} className={archivesLoading ? 'spin' : undefined} />
              {archivesLoading ? '刷新中…' : '刷新归档'}
            </button>
          </div>
          {archivesError ? (
            <div className="banner banner-error" role="alert">
              <span>{archivesError}</span>
              <button
                type="button"
                className="text-link"
                onClick={() => setArchiveReloadKey((value) => value + 1)}
              >
                重试
              </button>
            </div>
          ) : null}
          {!archivesError && archives.length === 0 ? (
            <p className="field-hint logs-archive-empty">
              {archivesLoading ? '正在加载归档记录…' : '还没有归档日志，点击“归档当前日志”可生成第一份归档。'}
            </p>
          ) : null}
          {archives.length > 0 ? (
            <div className="logs-archive-list">
              {archives.map((archive) => (
                <article className="logs-archive-item" key={archive.id}>
                  <div className="logs-archive-item-main">
                    <strong>{archive.id}</strong>
                    <span>{formatLogTime(archive.created_at)}</span>
                  </div>
                  <div className="logs-archive-item-meta">
                    <span>{archive.entry_count} 条</span>
                    <span>{formatBytes(archive.size_bytes)}</span>
                    <span>
                      {archive.trigger === 'auto'
                        ? '定时归档'
                        : archive.trigger === 'manual'
                          ? '手动归档'
                          : '归档'}
                    </span>
                    {archive.first_entry_at && archive.last_entry_at ? (
                      <span title={`${archive.first_entry_at} ~ ${archive.last_entry_at}`}>
                        时间范围 {formatLogTime(archive.first_entry_at)} ~{' '}
                        {formatLogTime(archive.last_entry_at)}
                      </span>
                    ) : null}
                  </div>
                  <div className="logs-archive-item-actions">
                    <a
                      className="btn btn-outline"
                      href={api.auditArchiveDownloadUrl(archive.id, 'jsonl')}
                      download
                    >
                      下载
                    </a>
                    <a
                      className="btn btn-ghost"
                      href={api.auditArchiveDownloadUrl(archive.id, 'csv')}
                      download
                    >
                      CSV
                    </a>
                    <a
                      className="btn btn-ghost"
                      href={api.auditArchiveDownloadUrl(archive.id, 'json')}
                      download
                    >
                      JSON
                    </a>
                  </div>
                </article>
              ))}
            </div>
          ) : null}
        </div>

      </section>
      ) : null}
    </div>
  )
}
