export type PlayMode = 'sequence' | 'repeat_all' | 'repeat_one' | 'shuffle'
export type OutputTarget = 'browser' | 'speaker'

export interface Track {
  id: string
  type: 'local' | 'online'
  source?: string
  remote_id?: string
  plugin_id?: string
  provider?: string
  title: string
  artist?: string
  album?: string
  duration: number
  cover?: string
  stream_url: string
  playlist_id?: string
  playlist_name?: string
  filename?: string
  plugin_item?: Record<string, unknown>
}

export interface Playlist {
  id: string
  name: string
  kind: 'system' | 'favorites' | 'folder'
  count: number
}

export interface AuthStatus {
  configured: boolean
  authenticated: boolean
  username: string
  lan: boolean
  csrf_token: string
  expires_at?: string
}

export interface AuthSessionInfo {
  id: string
  current: boolean
  created_at: string
  last_seen_at: string
  expires_at: string
  ip: string
  user_agent: string
}

export interface AuthSessionsResponse {
  sessions: AuthSessionInfo[]
}

export interface Device {
  did: string
  device_id: string
  hardware?: string
  name: string
  online: boolean
}

export interface DevicesPayload {
  devices: Device[]
  selected_did: string
  error?: string
}

export interface PlayingTrack extends Track {}

export interface PlayerState {
  target: OutputTarget
  device_did?: string
  playing: boolean
  track: Track | null
  queue: Track[]
  index: number
  mode: PlayMode
  volume: number
  position: number
  duration: number
  play_token: number
  updated_at: string
}

export type ThemeScheduleMode = 'daily' | 'weekdays' | 'interval'

export interface UpdateAsset {
  name: string
  url: string
  size?: number
  sha256?: string
}

export interface UpdateRelease {
  version: string
  tag_name?: string
  name?: string
  notes?: string
  page_url?: string
  published_at?: string
  assets?: UpdateAsset[]
}

export interface UpdateCheckResponse {
  current_version: string
  latest_version: string
  update_available: boolean
  release: UpdateRelease
  current_release?: UpdateRelease
  current_notes?: string
  platform?: string
  asset?: UpdateAsset
}

export interface UpdateUploadMeta {
  asset_name?: string
  version?: string
  sha256?: string
  size?: number
}

export type UpdateState = 'idle' | 'checking' | 'downloading' | 'installing' | 'restarting' | 'done' | 'error'

export interface UpdateStatusResponse {
  state: UpdateState
  current_version: string
  latest_version?: string
  update_available?: boolean
  release?: UpdateRelease
  downloaded?: number
  total?: number
  percent?: number
  message?: string
  error?: string
  updated_at?: string
}

export interface HealthResponse {
  status: string
  version: string
  uptime_seconds?: number
}

export interface AIRecommendTheme {
  id: string
  name: string
  keywords: string
  directory: string
  schedule_time: string
  schedule_mode: ThemeScheduleMode
  schedule_weekdays: number[]
  schedule_interval_days: number
  schedule_start_date: string
  voice_command: string
  count: number
  max_songs: number
  schedule_enabled: boolean
  created_at?: string
  last_refreshed_at?: string
}

export interface Settings {
  account: string
  password_set: boolean
  cookie_set: boolean
  hostname: string
  port: number
  music_path: string
  device_did: string
  proxy: string
  exclude_dirs: string[]
  online_source: string
  plugin_list_url: string
  voice_enabled: boolean
  voice_plugin_auto_upgrade: boolean
  fade_enabled: boolean
  playlist_start_mode: 'first' | 'random'
  playlist_play_mode: 'repeat_all' | 'shuffle'
  ai_select_enabled: boolean
  ai_api_url: string
  ai_api_key_set: boolean
  ai_model: string
  ai_recommend_themes: AIRecommendTheme[]
  upgrade_url: string
  log_archive_enabled: boolean
  log_archive_interval_days: number
  log_archive_last_run?: string
}

export interface ChangelogResponse {
  found: boolean
  content?: string
  path?: string
  updated_at?: string
}

export interface SystemInfo {
  version: string
  port: number
  bind: string
  config_path: string
  music_path: string
  lan_urls: string[]
  started_at: string
  uptime_seconds: number
}

export interface DirectoryEntry {
  name: string
  path: string
}

export interface DirectoryListResponse {
  path: string
  parent: string
  root: string
  writable: boolean
  dirs: DirectoryEntry[]
}

export interface LibraryStatus {
  scanning: boolean
  tracks: number
  last_scan: string
  error?: string
}

export interface LibraryEvent {
  status: LibraryStatus
  playlists: Playlist[]
}

export interface SettingsEnvelope {
  settings: Settings
  system: SystemInfo
  bound?: boolean
}

export interface Bootstrap {
  version: string
  bound: boolean
  binding_prompt_seen?: boolean
  access?: { lan: boolean }
  settings: Settings
  system: SystemInfo
  devices: DevicesPayload
  library: LibraryEvent
  favorites: Track[]
  player: PlayerState
  capabilities: { online_sources: string[] }
}

export interface LocalFolderInfo {
  id: string
  name: string
  track_count: number
  total_size: number
  total_duration: number
  created_at: string
}

export interface TracksResponse {
  playlist: string
  query: string
  total: number
  tracks: Track[]
}

export interface SearchResponse {
  query: string
  source: string
  page: number
  limit: number
  total: number
  has_more: boolean
  results: Track[]
  warnings?: string[]
}

export interface PluginVariable {
  key: string
  name?: string
  hint?: string
  type?: string
}

export interface PluginInfo {
  id: string
  name: string
  platform: string
  version?: string
  author?: string
  description?: string
  url: string
  upload_name?: string
  enabled: boolean
  methods: string[]
  supported_search_types?: string[]
  variables?: PluginVariable[]
  variable_values?: Record<string, string>
  error?: string
  installed_at: string
  updated_at: string
}

export interface PluginsResponse {
  plugins: PluginInfo[]
  list_url: string
}

export interface PluginStoreItem {
  name: string
  url: string
  version?: string
  installed: boolean
  plugin_id?: string
}

export interface PluginStoreResponse {
  url: string
  plugins: PluginStoreItem[]
}

export interface VoicePluginCommandInfo {
  id: string
  description?: string
  match?: string
  examples?: string[]
}

export interface VoicePluginVariable {
  key: string
  name?: string
  hint?: string
  type?: string
  group?: string
}

export interface VoicePluginHelpSection {
  title?: string
  items?: string[]
}

export interface VoicePluginHelp {
  intro?: string
  sections?: VoicePluginHelpSection[]
}

export interface VoicePluginInfo {
  id: string
  name: string
  version?: string
  author?: string
  description?: string
  help?: VoicePluginHelp
  file_name?: string
  enabled: boolean
  commands: VoicePluginCommandInfo[]
  variables?: VoicePluginVariable[]
  variable_values?: Record<string, string>
  config_actions?: string[]
  script?: string
  error?: string
  installed_at: string
  updated_at: string
  builtin?: boolean
  builtin_version?: string
  latest_version?: string
  update_available?: boolean
  update_check_url?: string
}

export interface VoicePluginMissingBuiltin {
  id: string
  name: string
  version?: string
  description?: string
  file_name?: string
}

export interface VoicePluginsResponse {
  plugins: VoicePluginInfo[]
  missing_builtins?: VoicePluginMissingBuiltin[]
}

export interface VoicePluginSavePayload {
  id?: string
  file_name?: string
  script: string
  enabled?: boolean
}

export interface VoicePluginUpdateCheck {
  plugin_id: string
  current_version?: string
  latest_version?: string
  update_available: boolean
  builtin?: boolean
  update_check_url?: string
  notes?: string
}

export interface VoicePluginTestResponse {
  matched: boolean
  plugin_id?: string
  plugin_name?: string
  command_id?: string
  result?: string
  error?: string
  hint?: string
}

export interface VoicePluginDevice {
  entity_id: string
  name: string
  domain?: string
  state?: string
  controllable?: boolean
}

export interface VoicePluginSharedDevice {
  plugin_id: string
  plugin_name?: string
  entity_id: string
  name?: string
  target?: string
  domain?: string
}

export interface VoicePluginSharedGroup {
  name: string
  devices: VoicePluginSharedDevice[]
}

export interface VoicePluginSharedSceneCondition {
  type: string
  start?: string
  end?: string
}

export interface VoicePluginSharedSceneStep {
  command: string
  condition?: VoicePluginSharedSceneCondition | null
}

export interface VoicePluginSharedScene {
  name: string
  aliases?: string[]
  steps: VoicePluginSharedSceneStep[]
  exit_steps?: VoicePluginSharedSceneStep[]
}

export interface VoicePluginSharedConfig {
  groups: VoicePluginSharedGroup[]
  scenes: VoicePluginSharedScene[]
}

export interface DownloadResponse {
  ok: boolean
  directory: string
  filename: string
  relative_path: string
  track?: Track
}

export interface DownloadDirsResponse {
  dirs: string[]
  default_dir: string
}

export interface SmartRecommendResponse {
  directory: string
  theme_id?: string
  theme_name?: string
  total: number
  added: number
  skipped: number
  failed: number
  tracks: Track[]
  errors?: string[]
  message: string
  themes?: SmartRecommendResponse[]
}

export interface AITestResponse {
  ok: boolean
  message: string
  model: string
  reply?: string
  latency_ms: number
}

export interface QRStartResponse {
  id: string
  qr_url: string
  expires_in: number
}

export interface QRStatusResponse {
  status: 'pending' | 'authenticated' | 'expired' | 'error'
  message?: string
}

export interface SettingsPatch {
  account?: string
  password?: string
  cookie?: string
  hostname?: string
  music_path?: string
  migrate_music_files?: boolean
  device_did?: string
  proxy?: string
  plugin_list_url?: string
  exclude_dirs?: string[]
  voice_enabled?: boolean
  voice_plugin_auto_upgrade?: boolean
  fade_enabled?: boolean
  playlist_start_mode?: 'first' | 'random'
  playlist_play_mode?: 'repeat_all' | 'shuffle'
  ai_select_enabled?: boolean
  ai_api_url?: string
  ai_api_key?: string
  ai_model?: string
  ai_recommend_themes?: AIRecommendTheme[]
  upgrade_url?: string
  log_archive_enabled?: boolean
  log_archive_interval_days?: number
}

export type View = 'library' | 'search' | 'queue' | 'help' | 'logs' | 'settings'

export type AuditLogType = 'auth' | 'playback' | 'voice' | 'settings' | 'plugin' | 'system'
export type AuditLogStatus = 'success' | 'failure' | 'info' | 'unmatched'

export interface AuditLogEntry {
  id: string
  time: string
  type: AuditLogType | string
  action: string
  status: AuditLogStatus | string
  message: string
  actor?: string
  ip?: string
  meta?: Record<string, unknown>
}

export interface AuditLogResponse {
  entries: AuditLogEntry[]
  total: number
  limit: number
  offset: number
}

export interface AuditArchiveInfo {
  id: string
  file_name?: string
  created_at: string
  entry_count: number
  first_entry_at?: string
  last_entry_at?: string
  size_bytes: number
  trigger?: string
}

export interface AuditArchiveListResponse {
  archives: AuditArchiveInfo[]
}

export interface AuditArchivedLogEntry extends AuditLogEntry {
  archive_id: string
}

export interface AuditArchiveQueryResponse {
  entries: AuditArchivedLogEntry[]
  total: number
  limit: number
  offset: number
}

export interface AuditArchiveCreateResponse {
  ok: boolean
  archived: number
  archive: AuditArchiveInfo
}

export interface RawLogLinkResponse {
  action: string
  url: string
  expires_at: string
  ttl_seconds: number
}

export interface ToastMessage {
  id: number
  kind: 'info' | 'success' | 'error'
  text: string
}
