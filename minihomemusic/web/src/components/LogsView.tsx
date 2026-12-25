import { useEffect, useRef, useState } from 'react'
import { api, type AuditLogQuery } from '../api'
import type { AuditLogEntry } from '../types'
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

export function LogsView() {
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

  const resetFilters = () => {
    setTypeFilter('')
    setStatusFilter('')
    setFromDate('')
    setToDate('')
    setKeyword('')
    setDebouncedKeyword('')
    setOffset(0)
  }

  const hasActiveFilters = Boolean(typeFilter || statusFilter || fromDate || toDate || keyword.trim() || debouncedKeyword)

  const refreshLogs = () => {
    if (loading) return
    setOffset(0)
    setReloadKey((value) => value + 1)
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
            CSV/JSON。
          </p>
        </div>
      </section>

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
            <a href="/api/logs" target="_blank" rel="noopener noreferrer">
              原始诊断日志
            </a>
            <a href="/api/logs?download=1">下载原始日志</a>
          </span>
        </div>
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
          {entries.map((entry) => {
            const hasMeta = Boolean(entry.meta && Object.keys(entry.meta).length > 0)
            return (
              <article key={entry.id} className="logs-entry">
                <div className="logs-entry-head">
                  <time className="logs-time" dateTime={entry.time}>
                    {formatLogTime(entry.time)}
                  </time>
                  <div className="logs-badges">
                    <span className={`logs-type is-${typeClass(entry.type)}`}>
                      {typeLabel(entry.type)}
                    </span>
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
                </div>
                {hasMeta ? (
                  <details className="logs-meta">
                    <summary>详细信息</summary>
                    <pre>{JSON.stringify(entry.meta, null, 2)}</pre>
                  </details>
                ) : null}
              </article>
            )
          })}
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
    </div>
  )
}
