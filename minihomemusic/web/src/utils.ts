import type { AIRecommendTheme, Playlist } from './types'

const mediaFileExtensions = new Set([
  'mp3',
  'flac',
  'm4a',
  'mp4',
  'm4b',
  'aac',
  'wav',
  'ogg',
  'oga',
  'opus',
  'webm',
])

export function hideMediaFileExtension(value: string): string {
  const trimmed = value.trim()
  if (!trimmed) return trimmed
  const dot = trimmed.lastIndexOf('.')
  if (dot <= 0 || dot >= trimmed.length - 1) return trimmed
  const separator = Math.max(trimmed.lastIndexOf('/'), trimmed.lastIndexOf('\\'))
  if (dot <= separator + 1) return trimmed
  if (!mediaFileExtensions.has(trimmed.slice(dot + 1).toLowerCase())) return trimmed
  return trimmed.slice(0, dot)
}

export function formatTime(seconds: number | null | undefined): string {
  if (seconds === null || seconds === undefined || !Number.isFinite(seconds) || seconds < 0) {
    return '0:00'
  }
  const total = Math.floor(seconds)
  const minutes = Math.floor(total / 60)
  const secs = total % 60
  if (minutes >= 60) {
    const hours = Math.floor(minutes / 60)
    const mins = minutes % 60
    return `${hours}:${String(mins).padStart(2, '0')}:${String(secs).padStart(2, '0')}`
  }
  return `${minutes}:${String(secs).padStart(2, '0')}`
}

export function formatTotalDuration(seconds: number): string {
  if (!Number.isFinite(seconds) || seconds <= 0) return '0 分钟'
  const minutes = Math.round(seconds / 60)
  if (minutes < 60) return `${Math.max(1, minutes)} 分钟`
  const hours = Math.floor(minutes / 60)
  const rest = minutes % 60
  return rest ? `${hours} 小时 ${rest} 分钟` : `${hours} 小时`
}

export function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes <= 0) return '0 B'
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let value = bytes
  let unit = 0
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024
    unit++
  }
  const digits = value >= 100 || unit === 0 ? 0 : value >= 10 ? 1 : 2
  return `${value.toFixed(digits)} ${units[unit]}`
}

export function formatDateTime(iso: string): string {
  if (!iso) return '—'
  const date = new Date(iso)
  if (Number.isNaN(date.getTime())) return '—'
  const now = new Date()
  const sameDay =
    date.getFullYear() === now.getFullYear() &&
    date.getMonth() === now.getMonth() &&
    date.getDate() === now.getDate()
  const time = date.toLocaleTimeString('zh-CN', { hour: '2-digit', minute: '2-digit' })
  if (sameDay) return `今天 ${time}`
  return `${date.getMonth() + 1} 月 ${date.getDate()} 日 ${time}`
}

export function playlistKindLabel(kind: string): string {
  switch (kind) {
    case 'system':
      return '系统歌单'
    case 'favorites':
      return '收藏歌单'
    case 'folder':
      return '文件夹歌单'
    default:
      return '歌单'
  }
}

function topFolderOf(raw: string): string {
  const cleaned = (raw || '').replace(/\\/g, '/').replace(/^\/+|\/+$/g, '').trim()
  if (!cleaned) return ''
  return cleaned.split('/').filter(Boolean)[0]?.trim().toLowerCase() || ''
}

export function themesForPlaylist(
  playlist: Playlist,
  themes: AIRecommendTheme[] | undefined,
): AIRecommendTheme[] {
  if (!themes || themes.length === 0 || playlist.kind !== 'folder') return []
  const target = playlist.name.trim().toLowerCase()
  return themes.filter((theme) => topFolderOf(theme.directory || theme.name) === target)
}

export function isAIThemeFolderName(name: string, themes: AIRecommendTheme[] | undefined): boolean {
  if (!themes || themes.length === 0) return false
  const target = name.trim().toLowerCase()
  if (!target) return false
  return themes.some((theme) => topFolderOf(theme.directory || theme.name) === target)
}

export function playlistThemeBadges(
  playlist: Playlist,
  themes: AIRecommendTheme[] | undefined,
): { ai: boolean; scheduled: boolean } {
  const matched = themesForPlaylist(playlist, themes)
  return {
    ai: matched.length > 0,
    scheduled: matched.some((theme) => theme.schedule_enabled),
  }
}

export function artistOrFallback(track: { artist?: string }): string {
  return track.artist?.trim() || '未知歌手'
}

export function cx(...values: Array<string | false | null | undefined>): string {
  return values.filter(Boolean).join(' ')
}
