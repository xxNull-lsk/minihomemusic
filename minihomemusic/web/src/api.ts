import type {
  AITestResponse,
  AuditArchiveCreateResponse,
  AuditArchiveListResponse,
  AuditArchiveQueryResponse,
  AuditLogResponse,
  AuthSessionsResponse,
  AuthStatus,
  Bootstrap,
  ChangelogResponse,
  DevicesPayload,
  DirectoryListResponse,
  LibraryEvent,
  LocalFolderInfo,
  PlayerState,
  Playlist,
  PlayMode,
  DownloadDirsResponse,
  DownloadResponse,
  HealthResponse,
  PluginInfo,
  PluginsResponse,
  PluginStoreResponse,
  QRStartResponse,
  RawLogLinkResponse,
  QRStatusResponse,
  SearchResponse,
  SettingsEnvelope,
  SettingsPatch,
  SmartRecommendResponse,
  Track,
  TracksResponse,
  UpdateCheckResponse,
  UpdateStatusResponse,
  UpdateUploadMeta,
  VoicePluginInfo,
  VoicePluginsResponse,
  VoicePluginSavePayload,
  VoicePluginSharedConfig,
  VoicePluginTestResponse,
  VoicePluginUpdateCheck,
} from './types'

export class ApiError extends Error {
  status: number
  code?: string

  constructor(message: string, status: number, code?: string) {
    super(message)
    this.name = 'ApiError'
    this.status = status
    this.code = code
  }
}

let csrfToken = ''

export function getCsrfToken(): string {
  return csrfToken
}

export function setCsrfToken(token: string): void {
  csrfToken = token || ''
}

function syncAuthCsrf(path: string, data: unknown): void {
  if (!path.startsWith('/api/auth/')) return
  if (!data || typeof data !== 'object' || !('csrf_token' in data)) return
  const token = (data as { csrf_token?: unknown }).csrf_token
  if (typeof token === 'string') csrfToken = token
}

async function request<T>(path: string, options: RequestInit = {}): Promise<T> {
  const headers = new Headers(options.headers)
  // 仅字符串 body（JSON）才设置 Content-Type；FormData 上传交由浏览器生成 multipart 边界
  if (options.body && typeof options.body === 'string' && !headers.has('Content-Type')) {
    headers.set('Content-Type', 'application/json')
  }
  const method = (options.method || 'GET').toUpperCase()
  if (method !== 'GET' && method !== 'HEAD' && method !== 'OPTIONS' && csrfToken) {
    if (!headers.has('X-CSRF-Token')) headers.set('X-CSRF-Token', csrfToken)
  }
  let response: Response
  try {
    response = await fetch(path, { ...options, headers, credentials: 'same-origin' })
  } catch {
    throw new ApiError('无法连接 MiniHomeMusic 服务，请确认程序仍在运行', 0)
  }
  const text = await response.text()
  let data: unknown = null
  if (text) {
    try {
      data = JSON.parse(text)
    } catch {
      data = text
    }
  }
  syncAuthCsrf(path, data)
  if (!response.ok) {
    let message = `请求失败 (${response.status})`
    let code: string | undefined
    if (data && typeof data === 'object' && 'error' in data) {
      const value = (data as { error?: unknown }).error
      if (typeof value === 'string' && value.trim()) message = value
    } else if (typeof data === 'string' && data.trim()) {
      message = data.trim().slice(0, 240)
    }
    if (data && typeof data === 'object' && 'code' in data) {
      const value = (data as { code?: unknown }).code
      if (typeof value === 'string') code = value
    }
    if (response.status === 401 && !path.startsWith('/api/auth/')) {
      if (typeof window !== 'undefined') {
        window.dispatchEvent(new Event('mhm:unauthorized'))
      }
    }
    throw new ApiError(message, response.status, code)
  }
  return data as T
}

const jsonBody = (value: unknown): RequestInit => ({
  method: 'POST',
  body: JSON.stringify(value),
})

export interface AccountUpdatePayload {
  current_password: string
  username?: string
  new_password?: string
}

export interface PlayPayload {
  track?: Track
  queue?: Track[]
  index?: number
  target?: 'browser' | 'speaker'
  device_did?: string
}

export interface SearchOnlineOptions {
  limit?: number
  source?: string
  page?: number
}

export interface AuditLogQuery {
  type?: string
  status?: string
  from?: string
  to?: string
  q?: string
  limit?: number
  offset?: number
}

export interface AuditArchiveQuery extends AuditLogQuery {
  archive_id?: string
}

function appendAuditFilter(search: URLSearchParams, params: AuditLogQuery): void {
  if (params.type) search.set('type', params.type)
  if (params.status) search.set('status', params.status)
  if (params.from) search.set('from', params.from)
  if (params.to) search.set('to', params.to)
  const keyword = params.q?.trim()
  if (keyword) search.set('q', keyword)
}

function auditQueryString(params: AuditLogQuery): string {
  const search = new URLSearchParams()
  appendAuditFilter(search, params)
  if (params.limit !== undefined) search.set('limit', String(params.limit))
  if (params.offset !== undefined) search.set('offset', String(params.offset))
  const query = search.toString()
  return query ? `?${query}` : ''
}

function auditArchiveQueryString(params: AuditArchiveQuery): string {
  const search = new URLSearchParams()
  appendAuditFilter(search, params)
  if (params.archive_id) search.set('archive_id', params.archive_id)
  if (params.limit !== undefined) search.set('limit', String(params.limit))
  if (params.offset !== undefined) search.set('offset', String(params.offset))
  const query = search.toString()
  return query ? `?${query}` : ''
}

export const api = {
  authStatus: () => request<AuthStatus>('/api/auth/status'),
  login: (username: string, password: string) =>
    request<AuthStatus>('/api/auth/login', jsonBody({ username, password })),
  setup: (username: string, password: string) =>
    request<AuthStatus>('/api/auth/setup', jsonBody({ username, password })),
  logout: async () => {
    const result = await request<{ ok: boolean }>('/api/auth/logout', { method: 'POST' })
    csrfToken = ''
    return result
  },
  logoutAll: async () => {
    const result = await request<{ ok: boolean }>('/api/auth/logout-all', { method: 'POST' })
    csrfToken = ''
    return result
  },
  authSessions: () => request<AuthSessionsResponse>('/api/auth/sessions'),
  revokeSession: (id: string) =>
    request<{ ok: boolean }>('/api/auth/sessions/revoke', jsonBody({ id })),
  updateAccount: (payload: AccountUpdatePayload) =>
    request<AuthStatus>('/api/auth/account', {
      method: 'PUT',
      body: JSON.stringify(payload),
    }),
  bootstrap: () => request<Bootstrap>('/api/bootstrap'),
  dismissBindingPrompt: () =>
    request<{ ok: boolean; binding_prompt_seen: boolean }>('/api/onboarding/dismiss', {
      method: 'POST',
    }),
  health: () => request<HealthResponse>('/api/health'),
  checkUpdate: () => request<UpdateCheckResponse>('/api/system/update/check'),
  applyUpdate: () =>
    request<UpdateStatusResponse>('/api/system/update/apply', { method: 'POST' }),
  uploadUpdate: (file: File, meta: UpdateUploadMeta = {}) => {
    const form = new FormData()
    form.append('file', file)
    if (meta.asset_name) form.append('asset_name', meta.asset_name)
    if (meta.version) form.append('version', meta.version)
    if (meta.sha256) form.append('sha256', meta.sha256)
    if (typeof meta.size === 'number' && Number.isFinite(meta.size)) {
      form.append('size', String(meta.size))
    }
    return request<UpdateStatusResponse>('/api/system/update/upload', {
      method: 'POST',
      body: form,
    })
  },
  updateStatus: () => request<UpdateStatusResponse>('/api/system/update/status'),
  systemChangelog: () => request<ChangelogResponse>('/api/system/changelog'),
  settings: () => request<SettingsEnvelope>('/api/settings'),
  auditLogs: (params: AuditLogQuery = {}) =>
    request<AuditLogResponse>(`/api/logs/audit${auditQueryString(params)}`),
  auditArchives: () => request<AuditArchiveListResponse>('/api/logs/archives'),
  archiveAuditLogs: () =>
    request<AuditArchiveCreateResponse>('/api/logs/archives', jsonBody({})),
  auditArchiveLogs: (params: AuditArchiveQuery = {}) =>
    request<AuditArchiveQueryResponse>(`/api/logs/archives/query${auditArchiveQueryString(params)}`),
  auditArchiveDownloadUrl: (id: string, format: 'jsonl' | 'csv' | 'json' = 'jsonl') => {
    const search = new URLSearchParams()
    search.set('id', id)
    search.set('format', format)
    return `/api/logs/archives/download?${search.toString()}`
  },
  rawLogLink: (action: 'view' | 'download') =>
    request<RawLogLinkResponse>('/api/logs/raw-link', jsonBody({ action })),
  auditExportUrl: (
    params: Omit<AuditLogQuery, 'limit' | 'offset'> = {},
    format: 'csv' | 'json' = 'csv',
  ) => {
    const search = new URLSearchParams()
    if (params.type) search.set('type', params.type)
    if (params.status) search.set('status', params.status)
    if (params.from) search.set('from', params.from)
    if (params.to) search.set('to', params.to)
    const keyword = params.q?.trim()
    if (keyword) search.set('q', keyword)
    search.set('format', format)
    return `/api/logs/audit/export?${search.toString()}`
  },
  listDirectories: (path?: string) =>
    request<DirectoryListResponse>(
      `/api/system/dirs${path ? `?path=${encodeURIComponent(path)}` : ''}`,
    ),
  libraryTracks: (playlist: string) =>
    request<TracksResponse>(`/api/library/tracks?id=${encodeURIComponent(playlist)}`),
  refreshLibrary: () => request<{ started: boolean }>('/api/library/refresh', { method: 'POST' }),
  libraryFolders: () => request<{ folders: LocalFolderInfo[] }>('/api/library/folders'),
  createFolderPlaylist: (name: string) =>
    request<{ playlist: Playlist; playlists: Playlist[] }>(
      '/api/library/folders',
      jsonBody({ name }),
    ),
  renameFolderPlaylist: (id: string, name: string) =>
    request<{ playlist: Playlist; folders: LocalFolderInfo[]; playlists: Playlist[] }>(
      '/api/library/folders/rename',
      jsonBody({ id, name }),
    ),
  deleteFolderPlaylist: (id: string) =>
    request<{ ok: boolean; playlists: Playlist[] }>(
      '/api/library/folders/delete',
      jsonBody({ id }),
    ),
  moveLibraryTrack: (id: string, targetPlaylistId: string) =>
    request<{ track: Track; playlists: Playlist[] }>(
      '/api/library/tracks/move',
      jsonBody({ id, target_playlist_id: targetPlaylistId }),
    ),
  copyLibraryTrack: (id: string, targetPlaylistId: string) =>
    request<{ track: Track; playlists: Playlist[] }>(
      '/api/library/tracks/copy',
      jsonBody({ id, target_playlist_id: targetPlaylistId }),
    ),
  deleteLibraryTrack: (id: string) =>
    request<{ ok: boolean; playlists: Playlist[] }>(
      '/api/library/tracks/delete',
      jsonBody({ id }),
    ),
  favorites: () => request<{ favorites: Track[] }>('/api/favorites'),
  toggleFavorite: (track: Track, favorite: boolean) =>
    request<{ favorites: Track[] }>(
      '/api/favorites',
      jsonBody({ track, favorite }),
    ),
  updateSettings: (patch: SettingsPatch) =>
    request<SettingsEnvelope>('/api/settings', {
      method: 'PUT',
      body: JSON.stringify(patch),
    }),
  refreshDevices: () => request<DevicesPayload>('/api/devices/refresh', { method: 'POST' }),
  qrStart: () => request<QRStartResponse>('/api/xiaomi/qr/start', { method: 'POST' }),
  qrStatus: (id: string) =>
    request<QRStatusResponse>(`/api/xiaomi/qr/status?id=${encodeURIComponent(id)}`),
  tts: (did: string, text: string) =>
    request<{ ok: boolean }>('/api/devices/tts', jsonBody({ did, text })),
  searchOnline: (query: string, options: SearchOnlineOptions = {}) => {
    const { limit = 24, source, page = 1 } = options
    const params = new URLSearchParams({
      q: query,
      page: String(page),
      limit: String(limit),
    })
    if (source) params.set('source', source)
    return request<SearchResponse>(`/api/search?${params.toString()}`)
  },
  downloadTrack: (track: Track, dir?: string) =>
    request<DownloadResponse>('/api/download', jsonBody({ track, dir: dir || '' })),
  downloadDirs: () => request<DownloadDirsResponse>('/api/download/dirs'),
  refreshSmartRecommendations: (themeId?: string) =>
    request<SmartRecommendResponse>(
      '/api/recommend/refresh',
      jsonBody(themeId ? { theme_id: themeId } : {}),
    ),
  testAI: (payload: { ai_api_url: string; ai_api_key: string; ai_model: string }) =>
    request<AITestResponse>('/api/ai/test', jsonBody(payload)),
  listPlugins: () => request<PluginsResponse>('/api/plugins'),
  fetchPluginStore: (url?: string) =>
    request<PluginStoreResponse>(
      `/api/plugins/store${url ? `?url=${encodeURIComponent(url)}` : ''}`,
    ),
  installPlugin: (url: string) =>
    request<{ plugin: PluginInfo }>('/api/plugins/install', jsonBody({ url })),
  uploadPlugin: (file: File) => {
    const form = new FormData()
    form.append('file', file)
    return request<{ plugin: PluginInfo }>('/api/plugins/upload', {
      method: 'POST',
      body: form,
    })
  },
  updatePlugin: (id: string) =>
    request<{ plugin: PluginInfo }>('/api/plugins/update', jsonBody({ id })),
  togglePlugin: (id: string, enabled: boolean) =>
    request<{ plugin: PluginInfo }>('/api/plugins/toggle', jsonBody({ id, enabled })),
  reorderPlugins: (ids: string[]) =>
    request<{ plugins: PluginInfo[] }>('/api/plugins/reorder', jsonBody({ ids })),
  removePlugin: (id: string) =>
    request<{ ok: boolean }>('/api/plugins/remove', jsonBody({ id })),
  savePluginVariables: (id: string, variables: Record<string, string>) =>
    request<{ plugin: PluginInfo }>('/api/plugins/variables', jsonBody({ id, variables })),
  listVoicePlugins: () => request<VoicePluginsResponse>('/api/voice/plugins'),
  saveVoicePlugin: (payload: VoicePluginSavePayload) =>
    request<{ plugin: VoicePluginInfo }>('/api/voice/plugins/save', jsonBody(payload)),
  uploadVoicePlugin: (file: File) => {
    const form = new FormData()
    form.append('file', file)
    return request<{ plugin: VoicePluginInfo }>('/api/voice/plugins/upload', {
      method: 'POST',
      body: form,
    })
  },
  toggleVoicePlugin: (id: string, enabled: boolean) =>
    request<{ plugin: VoicePluginInfo }>('/api/voice/plugins/toggle', jsonBody({ id, enabled })),
  checkVoicePluginUpdate: (id: string) =>
    request<VoicePluginUpdateCheck>(
      '/api/voice/plugins/check-update',
      jsonBody({ id }),
    ),
  upgradeVoicePlugin: (id: string) =>
    request<{ plugin: VoicePluginInfo }>('/api/voice/plugins/upgrade', jsonBody({ id })),
  restoreVoiceBuiltin: (id?: string) =>
    request<{ plugin?: VoicePluginInfo; plugins?: VoicePluginInfo[] }>(
      '/api/voice/plugins/restore-builtin',
      jsonBody(id ? { id } : {}),
    ),
  saveVoicePluginVariables: (id: string, variables: Record<string, string>) =>
    request<{ plugin: VoicePluginInfo }>(
      '/api/voice/plugins/variables',
      jsonBody({ id, variables }),
    ),
  runVoicePluginAction: (
    id: string,
    action: string,
    params?: Record<string, unknown>,
  ) =>
    request<{ result: unknown }>(
      '/api/voice/plugins/action',
      jsonBody({ id, action, params }),
    ),
  removeVoicePlugin: (id: string) =>
    request<{ ok: boolean }>('/api/voice/plugins/remove', jsonBody({ id })),
  testVoicePlugin: (query: string, id?: string) =>
    request<VoicePluginTestResponse>(
      '/api/voice/plugins/test',
      jsonBody(id ? { query, id } : { query }),
    ),
  listVoicePluginShared: () => request<VoicePluginSharedConfig>('/api/voice/plugins/shared'),
  saveVoicePluginShared: (payload: VoicePluginSharedConfig) =>
    request<VoicePluginSharedConfig>('/api/voice/plugins/shared/save', jsonBody(payload)),

  play: (payload: PlayPayload) => request<PlayerState>('/api/player/play', jsonBody(payload)),
  pause: () => request<PlayerState>('/api/player/pause', { method: 'POST' }),
  resume: () => request<PlayerState>('/api/player/resume', { method: 'POST' }),
  stop: () => request<PlayerState>('/api/player/stop', { method: 'POST' }),
  next: (auto = false) => request<PlayerState>('/api/player/next', jsonBody({ auto })),
  prev: () => request<PlayerState>('/api/player/prev', { method: 'POST' }),
  setMode: (mode: PlayMode) => request<PlayerState>('/api/player/mode', jsonBody({ mode })),
  setVolume: (volume: number) =>
    request<PlayerState>('/api/player/volume', jsonBody({ volume })),
  setTarget: (target: 'browser' | 'speaker', deviceDid?: string) =>
    request<PlayerState>(
      '/api/player/target',
      jsonBody({ target, device_did: deviceDid || '' }),
    ),
  seek: (position: number) => request<PlayerState>('/api/player/seek', jsonBody({ position })),
  syncPosition: (position: number) =>
    request<{ ok: boolean }>('/api/player/sync', jsonBody({ position })).catch(() => ({ ok: false })),
  removeFromQueue: (index: number) =>
    request<PlayerState>('/api/player/queue/remove', jsonBody({ index })),
  clearQueue: () =>
    request<PlayerState>('/api/player/queue/clear', { method: 'POST' }),
}

export function parseSSE<T>(event: MessageEvent<string>): T | null {
  try {
    return JSON.parse(event.data) as T
  } catch {
    return null
  }
}

export type LibrarySSEEvent = LibraryEvent
