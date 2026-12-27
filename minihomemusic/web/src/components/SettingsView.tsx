import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import type { ChangeEvent, FormEvent, ReactNode } from 'react'
import { api } from '../api'
import type {
  AIRecommendTheme,
  AuditArchiveInfo,
  AuthSessionInfo,
  AuthStatus,
  ChangelogResponse,
  DevicesPayload,
  HealthResponse,
  LibraryEvent,
  LocalFolderInfo,
  PluginInfo,
  PluginStoreItem,
  Settings,
  SettingsEnvelope,
  SettingsPatch,
  SystemInfo,
  ThemeScheduleMode,
  UpdateCheckResponse,
  UpdateState,
  UpdateStatusResponse,
  VoicePluginDevice,
  VoicePluginInfo,
  VoicePluginMissingBuiltin,
  VoicePluginSharedConfig,
  VoicePluginSharedDevice,
  VoicePluginSharedGroup,
  VoicePluginSharedScene,
  VoicePluginSharedSceneCondition,
  VoicePluginSharedSceneStep,
  VoicePluginTestResponse,
  VoicePluginUpdateCheck,
} from '../types'
import {
  IconCheck,
  IconDownload,
  IconFolder,
  IconHeadphones,
  IconLibrary,
  IconLog,
  IconNote,
  IconPlus,
  IconQrCode,
  IconRefresh,
  IconSearch,
  IconSettings,
  IconShield,
  IconSparkles,
  IconSpeaker,
  IconTrash,
} from '../icons'
import { cx, formatBytes, formatDateTime, formatTotalDuration, isAIThemeFolderName } from '../utils'
import { QRLoginPanel } from './QRLogin'
import { DirectoryPicker } from './DirectoryPicker'

export type SettingsCategoryId =
  | 'account'
  | 'security'
  | 'playback'
  | 'library'
  | 'plugins'
  | 'voice'
  | 'ai'
  | 'network'
  | 'logs'
  | 'about'

export interface ThemeActionRequest {
  type: 'create' | 'delete'
  themeId?: string
  nonce: number
}

const settingsCategories = [
  { id: 'account' as const, label: '智能音箱', icon: IconSpeaker },
  { id: 'security' as const, label: '账号与安全', icon: IconShield },
  { id: 'playback' as const, label: '播放与访问', icon: IconHeadphones },
  { id: 'library' as const, label: '本地曲库', icon: IconLibrary },
  { id: 'plugins' as const, label: '下载插件', icon: IconDownload },
  { id: 'voice' as const, label: '语音插件', icon: IconSparkles },
  { id: 'ai' as const, label: 'AI 推荐', icon: IconNote },
  { id: 'network' as const, label: '在线与网络', icon: IconSearch },
  { id: 'logs' as const, label: '日志归档', icon: IconLog },
  { id: 'about' as const, label: '关于', icon: IconSettings },
] as const

interface SettingsViewProps {
  settings: Settings
  system: SystemInfo
  devices: DevicesPayload
  library: LibraryEvent
  plugins: PluginInfo[]
  auth: AuthStatus
  category: SettingsCategoryId
  onCategoryChange: (category: SettingsCategoryId) => void
  themeActionRequest?: ThemeActionRequest | null
  onThemeActionHandled?: () => void
  onSettingsSaved: (envelope: SettingsEnvelope) => void
  onDevicesRefreshed: (payload: DevicesPayload) => void
  onPluginsRefresh: () => Promise<void>
  onRefreshLibrary: () => void
  onLogout: () => void
  onAuthUpdated: (status: AuthStatus) => void
  onSettingsReload: () => Promise<void>
  onOpenLogs?: (tab: 'current' | 'archive') => void
  onToast: (kind: 'success' | 'error' | 'info', text: string) => void
}

interface SettingsForm {
  account: string
  password: string
  cookie: string
  hostname: string
  musicPath: string
  deviceDid: string
  proxy: string
  pluginListUrl: string
  excludeDirs: string
  voiceEnabled: boolean
  voicePluginAutoUpgrade: boolean
  fadeEnabled: boolean
  playlistStartMode: 'first' | 'random'
  playlistPlayMode: 'repeat_all' | 'shuffle'
  aiSelectEnabled: boolean
  aiApiUrl: string
  aiApiKey: string
  aiModel: string
  aiRecommendThemes: AIRecommendTheme[]
  upgradeUrl: string
}

function formFromSettings(settings: Settings): SettingsForm {
  return {
    account: settings.account || '',
    password: '',
    cookie: '',
    hostname: settings.hostname || '',
    musicPath: settings.music_path || '',
    deviceDid: settings.device_did || '',
    proxy: settings.proxy || '',
    pluginListUrl: settings.plugin_list_url || '',
    excludeDirs: (settings.exclude_dirs || []).join(', '),
    voiceEnabled: settings.voice_enabled !== false,
    voicePluginAutoUpgrade: settings.voice_plugin_auto_upgrade !== false,
    fadeEnabled: settings.fade_enabled !== false,
    playlistStartMode: settings.playlist_start_mode === 'first' ? 'first' : 'random',
    playlistPlayMode: settings.playlist_play_mode === 'repeat_all' ? 'repeat_all' : 'shuffle',
    aiSelectEnabled: Boolean(settings.ai_select_enabled),
    aiApiUrl: settings.ai_api_url || '',
    aiApiKey: '',
    aiModel: settings.ai_model || '',
    aiRecommendThemes: (settings.ai_recommend_themes || []).map((theme) => ({ ...theme })),
    upgradeUrl: settings.upgrade_url || '',
  }
}

function parseExcludes(raw: string): string[] {
  return raw
    .split(/[,，\n]/)
    .map((value) => value.trim())
    .filter(Boolean)
}

const themeWeekdayOptions = [
  { value: 1, label: '周一' },
  { value: 2, label: '周二' },
  { value: 3, label: '周三' },
  { value: 4, label: '周四' },
  { value: 5, label: '周五' },
  { value: 6, label: '周六' },
  { value: 7, label: '周日' },
] as const

function localDateInputValue(date = new Date()): string {
  const pad = (value: number) => String(value).padStart(2, '0')
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}`
}

function formatThemeSchedule(theme: AIRecommendTheme): string {
  const times = theme.schedule_time || '08:00'
  if (theme.schedule_mode === 'weekdays') {
    const selected = themeWeekdayOptions.filter((day) => (theme.schedule_weekdays || []).includes(day.value))
    if (selected.length === 0) return `未选择星期 · ${times}`
    return `每周${selected.map((day) => day.label.replace('周', '')).join('、')} ${times}`
  }
  if (theme.schedule_mode === 'interval') {
    const days = theme.schedule_interval_days || 2
    const start = theme.schedule_start_date ? `，从 ${theme.schedule_start_date} 起` : ''
    return `每 ${days} 天${start} ${times}`
  }
  return `每天 ${times}`
}

function truncateUserAgent(value: string): string {
  const text = (value || '').trim()
  if (!text) return '未知设备'
  return text.length > 72 ? `${text.slice(0, 72)}…` : text
}

function formatSessionExpiry(value?: string): string {
  if (!value) return '—'
  const date = new Date(value)
  if (Number.isNaN(date.getTime())) return '—'
  return formatDateTime(value)
}

const VOICE_PLUGIN_EXAMPLE = String.raw`module.exports = {
  name: "我的语音插件",
  version: "1.0.0",
  author: "allan",
  description: "用 JS 扩展语音指令",
  timeout_ms: 30000,
  commands: [
    {
      id: "greet",
      description: "打个招呼",
      match: "打个招呼",
      handler(ctx) {
        return "你好，语音插件已执行";
      }
    },
    {
      id: "calc",
      description: "计算两个数字之和",
      match: /^计算 (\d+) 加 (\d+)$/,
      handler(ctx, match) {
        return String(Number(match[1]) + Number(match[2]));
      }
    },
    {
      id: "time",
      description: "调用外部程序获取时间",
      match: "查看系统时间",
      handler(ctx) {
        const res = ctx.exec("date", ["+%Y-%m-%d %H:%M:%S"]);
        return res.stdout.trim();
      }
    },
    {
      id: "weather",
      description: "调用网络接口（前缀匹配，ctx.arg 为前缀后的参数）",
      prefix: "查询天气",
      handler(ctx) {
        const res = ctx.http.get("https://api.example.com/weather?city=" + encodeURIComponent(ctx.arg.trim()));
        if (!res.ok) throw new Error("HTTP " + res.status);
        const data = JSON.parse(res.body);
        return data.summary || res.body;
      }
    }
  ]
};`

const BUILTIN_VOICE_ACCESS_PLUGIN_IDS = new Set([
  'builtin-home-assistant',
  'builtin-nexhome',
  'builtin-mijia',
])
const VOICE_DEVICE_ACCESS_MODE_KEY = 'deviceAccessMode'
const VOICE_DEVICE_ACCESS_LIST_KEY = 'deviceAccessList'
type VoiceDeviceAccessMode = 'all' | 'whitelist' | 'blacklist'

function parseVoiceDeviceAccessMode(raw: string | undefined): VoiceDeviceAccessMode {
  const value = (raw || '').trim().toLowerCase()
  if (value === 'whitelist' || value === 'allowlist' || value === 'allow') return 'whitelist'
  if (value === 'blacklist' || value === 'denylist' || value === 'deny') return 'blacklist'
  return 'all'
}

function parseVoiceDeviceAccessList(raw: string | undefined): string[] {
  const text = (raw || '').trim()
  if (!text) return []
  let items: unknown[] | null = null
  try {
    const parsed = JSON.parse(text)
    if (Array.isArray(parsed)) items = parsed
  } catch {
    items = null
  }
  const source = items || text.split(/[,，、\n]/)
  const seen = new Set<string>()
  const out: string[] = []
  for (const item of source) {
    if (typeof item !== 'string') continue
    const id = item.trim()
    if (!id || seen.has(id)) continue
    seen.add(id)
    out.push(id)
  }
  return out
}

function isNexhomeVoicePlugin(plugin: VoicePluginInfo | null | undefined): boolean {
  if (!plugin) return false
  return [plugin.id, plugin.file_name, plugin.name].some((value) =>
    (value || '').toLowerCase().includes('nexhome'),
  )
}

function parseVoiceDeviceAliases(
  raw: string | undefined,
  devices: VoicePluginDevice[],
): Record<string, string> {
  const map: Record<string, string> = {}
  if (!raw || !raw.trim()) return map
  let data: unknown
  try {
    data = JSON.parse(raw)
  } catch {
    return map
  }
  if (!data || typeof data !== 'object' || Array.isArray(data)) return map
  const ids = new Set(devices.map((device) => device.entity_id))
  for (const [key, value] of Object.entries(data as Record<string, unknown>)) {
    if (ids.has(key)) {
      if (typeof value === 'string') {
        map[key] = value
      } else if (Array.isArray(value) && typeof value[0] === 'string') {
        map[key] = value[0]
      }
      continue
    }
    const targets =
      typeof value === 'string'
        ? [value]
        : Array.isArray(value)
          ? value.filter((item): item is string => typeof item === 'string')
          : []
    for (const target of targets) {
      if (ids.has(target) && !map[target]) {
        map[target] = key
      }
    }
  }
  return map
}

interface VoicePluginDeviceGroup {
  name: string
  entity_ids: string[]
}

function normalizeVoiceGroupMemberList(value: unknown): string[] {
  const raw =
    typeof value === 'string'
      ? value.split(/[,，\n]/)
      : Array.isArray(value)
        ? value.filter((item): item is string => typeof item === 'string')
        : []
  const seen = new Set<string>()
  const ids: string[] = []
  for (const item of raw) {
    const id = item.trim()
    if (!id || seen.has(id)) continue
    seen.add(id)
    ids.push(id)
  }
  return ids
}

function parseVoiceDeviceGroups(raw: string | undefined): VoicePluginDeviceGroup[] {
  if (!raw || !raw.trim()) return []
  let data: unknown
  try {
    data = JSON.parse(raw)
  } catch {
    return []
  }
  if (!data || typeof data !== 'object') return []
  const groups: VoicePluginDeviceGroup[] = []
  const pushGroup = (name: unknown, members: unknown) => {
    const groupName = typeof name === 'string' ? name.trim() : ''
    if (!groupName) return
    const entityIds = normalizeVoiceGroupMemberList(members)
    if (entityIds.length === 0) return
    const existingIndex = groups.findIndex((group) => group.name === groupName)
    if (existingIndex >= 0) {
      groups[existingIndex] = { name: groupName, entity_ids: entityIds }
    } else {
      groups.push({ name: groupName, entity_ids: entityIds })
    }
  }
  if (Array.isArray(data)) {
    for (const item of data) {
      if (!item || typeof item !== 'object') continue
      const record = item as Record<string, unknown>
      pushGroup(
        record.name ?? record.group ?? record.title,
        record.entities ?? record.members ?? record.devices ?? record.targets,
      )
    }
    return groups
  }
  for (const [name, value] of Object.entries(data as Record<string, unknown>)) {
    pushGroup(name, value)
  }
  return groups
}

function serializeVoiceDeviceGroups(groups: VoicePluginDeviceGroup[]): Record<string, string[]> {
  const map: Record<string, string[]> = {}
  for (const group of groups) {
    const name = group.name.trim()
    if (!name) continue
    const entityIds = normalizeVoiceGroupMemberList(group.entity_ids)
    if (entityIds.length === 0) continue
    map[name] = entityIds
  }
  return map
}

interface VoicePluginScene {
  name: string
  steps: string[]
}

function normalizeVoiceSceneSteps(value: unknown): string[] {
  const raw =
    typeof value === 'string'
      ? value.split(/[,，\n]/)
      : Array.isArray(value)
        ? value.filter((item): item is string => typeof item === 'string')
        : []
  const seen = new Set<string>()
  const steps: string[] = []
  for (const item of raw) {
    const step = item.trim()
    if (!step || seen.has(step)) continue
    seen.add(step)
    steps.push(step)
  }
  return steps
}

function normalizeVoiceSharedName(value: string): string {
  return value
    .trim()
    .toLowerCase()
    .replace(/[\s\u3000_\-,，。.、;；:：'"“”‘’()（）\[\]【】的·•－]/g, '')
}

function parseVoicePluginScenes(raw: string | undefined): VoicePluginScene[] {
  if (!raw || !raw.trim()) return []
  let data: unknown
  try {
    data = JSON.parse(raw)
  } catch {
    return []
  }
  if (!data || typeof data !== 'object') return []
  const scenes: VoicePluginScene[] = []
  const pushScene = (name: unknown, stepsRaw: unknown) => {
    const sceneName = typeof name === 'string' ? name.trim() : ''
    if (!sceneName) return
    const steps = normalizeVoiceSceneSteps(stepsRaw)
    if (steps.length === 0) return
    const existingIndex = scenes.findIndex((scene) => scene.name === sceneName)
    if (existingIndex >= 0) {
      scenes[existingIndex] = { name: sceneName, steps }
    } else {
      scenes.push({ name: sceneName, steps })
    }
  }
  if (Array.isArray(data)) {
    for (const item of data) {
      if (!item || typeof item !== 'object') continue
      const record = item as Record<string, unknown>
      pushScene(
        record.name ?? record.scene ?? record.title,
        record.steps ?? record.commands ?? record.actions,
      )
    }
    return scenes
  }
  for (const [name, value] of Object.entries(data as Record<string, unknown>)) {
    pushScene(name, value)
  }
  return scenes
}

function serializeVoicePluginScenes(scenes: VoicePluginScene[]): Record<string, string[]> {
  const map: Record<string, string[]> = {}
  for (const scene of scenes) {
    const name = scene.name.trim()
    if (!name) continue
    const steps = normalizeVoiceSceneSteps(scene.steps)
    if (steps.length === 0) continue
    map[name] = steps
  }
  return map
}

function parseVoicePluginDeviceList(raw: unknown): VoicePluginDevice[] {
  if (!Array.isArray(raw)) return []
  return raw
    .filter(
      (item): item is VoicePluginDevice =>
        Boolean(item) &&
        typeof item === 'object' &&
        typeof (item as VoicePluginDevice).entity_id === 'string',
    )
    .map((item) => ({
      entity_id: item.entity_id,
      name: typeof item.name === 'string' ? item.name : item.entity_id,
      domain: typeof item.domain === 'string' ? item.domain : '',
      state: typeof item.state === 'string' ? item.state : '',
      controllable: Boolean(item.controllable),
    }))
}

function sharedDeviceKey(pluginId: string, entityId: string): string {
  return `${pluginId}::${entityId}`
}

interface VoiceSharedDeviceChoice extends VoicePluginSharedDevice {
  plugin_name: string
  state?: string
  controllable?: boolean
  key: string
}

function parseVoiceSharedGroups(raw: unknown): VoicePluginSharedGroup[] {
  if (!Array.isArray(raw)) return []
  const groups: VoicePluginSharedGroup[] = []
  for (const item of raw) {
    if (!item || typeof item !== 'object') continue
    const record = item as Record<string, unknown>
    const name = typeof record.name === 'string' ? record.name.trim() : ''
    if (!name) continue
    const devices: VoicePluginSharedDevice[] = []
    const seen = new Set<string>()
    const rawDevices = Array.isArray(record.devices) ? record.devices : []
    for (const rawDevice of rawDevices) {
      if (!rawDevice || typeof rawDevice !== 'object') continue
      const d = rawDevice as Record<string, unknown>
      const pluginId = typeof d.plugin_id === 'string' ? d.plugin_id.trim() : ''
      const entityId = typeof d.entity_id === 'string' ? d.entity_id.trim() : ''
      if (!pluginId || !entityId) continue
      const key = sharedDeviceKey(pluginId, entityId)
      if (seen.has(key)) continue
      seen.add(key)
      devices.push({
        plugin_id: pluginId,
        plugin_name: typeof d.plugin_name === 'string' ? d.plugin_name.trim() : '',
        entity_id: entityId,
        name: typeof d.name === 'string' ? d.name.trim() : '',
        target: typeof d.target === 'string' ? d.target.trim() : '',
        domain: typeof d.domain === 'string' ? d.domain.trim() : '',
      })
    }
    if (devices.length === 0) continue
    groups.push({ name, devices })
  }
  return groups
}

function normalizeVoiceSharedSceneCondition(
  raw: unknown,
): VoicePluginSharedSceneCondition | null {
  if (!raw || typeof raw !== 'object') return null
  const record = raw as Record<string, unknown>
  const type = typeof record.type === 'string' ? record.type.trim().toLowerCase() : ''
  if (type !== 'time_range') return null
  const start = typeof record.start === 'string' ? record.start.trim() : ''
  const end = typeof record.end === 'string' ? record.end.trim() : ''
  if (!start || !end) return null
  return { type: 'time_range', start, end }
}

function normalizeVoiceSharedSceneSteps(raw: unknown): VoicePluginSharedSceneStep[] {
  const items =
    typeof raw === 'string'
      ? raw.split(/[,，\n]/)
      : Array.isArray(raw)
        ? raw
        : []
  const seen = new Set<string>()
  const steps: VoicePluginSharedSceneStep[] = []
  for (const item of items) {
    let command = ''
    let condition: VoicePluginSharedSceneCondition | null = null
    if (typeof item === 'string') {
      command = item.trim()
    } else if (item && typeof item === 'object') {
      const record = item as Record<string, unknown>
      command = typeof record.command === 'string' ? record.command.trim() : ''
      condition = normalizeVoiceSharedSceneCondition(record.condition)
    }
    if (!command) continue
    const key = `${command}\u0000${condition ? `${condition.type}|${condition.start}|${condition.end}` : ''}`
    if (seen.has(key)) continue
    seen.add(key)
    steps.push(condition ? { command, condition } : { command })
  }
  return steps
}

function normalizeClockTimeInput(value: string): string | null {
  const match = /^(\d{1,2}):(\d{2})$/.exec(value.trim())
  if (!match) return null
  const hour = Number(match[1])
  const minute = Number(match[2])
  if (!Number.isInteger(hour) || !Number.isInteger(minute) || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    return null
  }
  return `${String(hour).padStart(2, '0')}:${String(minute).padStart(2, '0')}`
}

function isOvernightClockRange(start: string, end: string): boolean {
  const normalizedStart = normalizeClockTimeInput(start)
  const normalizedEnd = normalizeClockTimeInput(end)
  return Boolean(normalizedStart && normalizedEnd && normalizedStart > normalizedEnd)
}

interface ClockTimeInputProps {
  value: string
  ariaLabel: string
  disabled?: boolean
  onChange: (value: string) => void
}

// ClockTimeInput always uses the 24-hour HH:MM format instead of the
// browser-locale dependent native time picker (which may show AM/PM).
function ClockTimeInput({ value, ariaLabel, disabled, onChange }: ClockTimeInputProps) {
  return (
    <input
      type="text"
      value={value}
      placeholder="HH:MM"
      maxLength={5}
      inputMode="numeric"
      autoComplete="off"
      spellCheck={false}
      disabled={disabled}
      aria-label={ariaLabel}
      title="24 小时制，格式 HH:MM"
      onChange={(event) => onChange(event.target.value.replace(/：/g, ':'))}
      onBlur={(event) => {
        const normalized = normalizeClockTimeInput(event.target.value)
        if (normalized && normalized !== value) onChange(normalized)
      }}
    />
  )
}

function updateVoiceSharedSceneStepCommand(
  steps: VoicePluginSharedSceneStep[],
  index: number,
  value: string,
): VoicePluginSharedSceneStep[] {
  return steps.map((step, i) => (i === index ? { ...step, command: value } : step))
}

function toggleVoiceSharedSceneStepCondition(
  steps: VoicePluginSharedSceneStep[],
  index: number,
  enabled: boolean,
): VoicePluginSharedSceneStep[] {
  return steps.map((step, i) => {
    if (i !== index) return step
    if (!enabled) return { command: step.command }
    const condition =
      step.condition && step.condition.type === 'time_range'
        ? step.condition
        : { type: 'time_range', start: '08:00', end: '22:00' }
    return { ...step, condition }
  })
}

function updateVoiceSharedSceneStepCondition(
  steps: VoicePluginSharedSceneStep[],
  index: number,
  field: 'start' | 'end',
  value: string,
): VoicePluginSharedSceneStep[] {
  return steps.map((step, i) => {
    if (i !== index) return step
    const base =
      step.condition && step.condition.type === 'time_range'
        ? step.condition
        : { type: 'time_range', start: '08:00', end: '22:00' }
    return { ...step, condition: { ...base, [field]: value } }
  })
}

function moveVoiceSharedSceneStep(
  steps: VoicePluginSharedSceneStep[],
  index: number,
  delta: number,
): VoicePluginSharedSceneStep[] {
  const targetIndex = index + delta
  if (targetIndex < 0 || targetIndex >= steps.length) return steps
  const next = [...steps]
  ;[next[index], next[targetIndex]] = [next[targetIndex], next[index]]
  return next
}

function removeVoiceSharedSceneStep(
  steps: VoicePluginSharedSceneStep[],
  index: number,
): VoicePluginSharedSceneStep[] {
  return steps.filter((_, i) => i !== index)
}

function collectVoiceSharedSceneDraftSteps(
  drafts: VoicePluginSharedSceneStep[],
  pendingInput: string,
  exitActions: boolean,
): { steps?: VoicePluginSharedSceneStep[]; error?: string } {
  if (drafts.some((step) => !step.command.trim())) {
    return {
      error: exitActions
        ? '退出动作步骤不能为空，请填写或移除空白步骤'
        : '情景模式步骤不能为空，请填写或移除空白步骤',
    }
  }
  const steps: VoicePluginSharedSceneStep[] = []
  for (const step of drafts) {
    const command = step.command.trim()
    if (step.condition && step.condition.type === 'time_range') {
      const start = normalizeClockTimeInput(step.condition.start || '')
      const end = normalizeClockTimeInput(step.condition.end || '')
      if (!start || !end) {
        return {
          error: exitActions
            ? '请填写退出动作步骤的有效前置条件时间段（HH:MM）'
            : '请填写有效的前置条件时间段（HH:MM）',
        }
      }
      if (start === end) {
        return {
          error: exitActions
            ? '退出动作步骤的前置条件开始和结束时间不能相同'
            : '前置条件的开始和结束时间不能相同',
        }
      }
      steps.push({ command, condition: { type: 'time_range', start, end } })
    } else {
      steps.push({ command })
    }
  }
  const pending = pendingInput.trim()
  if (pending) steps.push({ command: pending })
  return { steps: normalizeVoiceSharedSceneSteps(steps) }
}

interface VoiceSceneStepEditorProps {
  steps: VoicePluginSharedSceneStep[]
  inputValue: string
  fieldLabel: string
  inputPlaceholder: string
  ariaPrefix: string
  emptyHint: string
  hint?: string
  disabled: boolean
  onInputChange: (value: string) => void
  onAddStep: () => void
  onChangeCommand: (index: number, value: string) => void
  onToggleCondition: (index: number, enabled: boolean) => void
  onChangeCondition: (index: number, field: 'start' | 'end', value: string) => void
  onMoveStep: (index: number, delta: number) => void
  onRemoveStep: (index: number) => void
}

function VoiceSceneStepEditor({
  steps,
  inputValue,
  fieldLabel,
  inputPlaceholder,
  ariaPrefix,
  emptyHint,
  hint,
  disabled,
  onInputChange,
  onAddStep,
  onChangeCommand,
  onToggleCondition,
  onChangeCondition,
  onMoveStep,
  onRemoveStep,
}: VoiceSceneStepEditorProps) {
  return (
    <>
      <div className="voice-plugin-scene-step-editor">
        <label className="field voice-plugin-scene-step-field">
          <span>{fieldLabel}</span>
          <input
            type="text"
            value={inputValue}
            onChange={(event) => onInputChange(event.target.value)}
            onKeyDown={(event) => {
              if (event.key === 'Enter') {
                event.preventDefault()
                onAddStep()
              }
            }}
            placeholder={inputPlaceholder}
            spellCheck={false}
            disabled={disabled}
          />
        </label>
        <button type="button" className="btn btn-outline" onClick={onAddStep} disabled={disabled}>
          添加步骤
        </button>
      </div>
      {hint ? <p className="field-hint">{hint}</p> : null}
      {steps.length > 0 ? (
        <ol className="voice-plugin-scene-draft-steps">
          {steps.map((step, stepIndex) => (
            <li
              className="voice-plugin-scene-draft-step voice-plugin-scene-draft-step-editable"
              key={stepIndex}
            >
              <div className="voice-plugin-scene-draft-step-main">
                <span className="voice-plugin-scene-step-index">{stepIndex + 1}.</span>
                <input
                  className="voice-plugin-scene-step-input"
                  type="text"
                  value={step.command}
                  onChange={(event) => onChangeCommand(stepIndex, event.target.value)}
                  aria-label={`${ariaPrefix}第 ${stepIndex + 1} 步语音指令`}
                  spellCheck={false}
                  disabled={disabled}
                />
                <div className="voice-plugin-scene-step-actions">
                  <button
                    type="button"
                    className="btn btn-ghost voice-plugin-scene-step-btn"
                    onClick={() => onMoveStep(stepIndex, -1)}
                    disabled={disabled || stepIndex === 0}
                    aria-label={`上移第 ${stepIndex + 1} 步`}
                  >
                    上移
                  </button>
                  <button
                    type="button"
                    className="btn btn-ghost voice-plugin-scene-step-btn"
                    onClick={() => onMoveStep(stepIndex, 1)}
                    disabled={disabled || stepIndex === steps.length - 1}
                    aria-label={`下移第 ${stepIndex + 1} 步`}
                  >
                    下移
                  </button>
                  <button
                    type="button"
                    className="btn btn-danger-ghost voice-plugin-scene-step-btn"
                    onClick={() => onRemoveStep(stepIndex)}
                    disabled={disabled}
                    aria-label={`移除第 ${stepIndex + 1} 步`}
                  >
                    移除
                  </button>
                </div>
              </div>
              <div className="voice-plugin-scene-draft-step-condition">
                <label className="voice-plugin-scene-condition-toggle">
                  <input
                    type="checkbox"
                    checked={Boolean(step.condition)}
                    onChange={(event) => onToggleCondition(stepIndex, event.target.checked)}
                    disabled={disabled}
                  />
                  <span>仅在时间段内执行（前置条件）</span>
                </label>
                {step.condition ? (
                  <div className="voice-plugin-scene-condition-times">
                    <label className="voice-plugin-scene-condition-time">
                      <span>开始</span>
                      <ClockTimeInput
                        value={step.condition.start || ''}
                        onChange={(next) => onChangeCondition(stepIndex, 'start', next)}
                        disabled={disabled}
                        ariaLabel={`第 ${stepIndex + 1} 步前置条件开始时间（24 小时制 HH:MM）`}
                      />
                    </label>
                    <span className="voice-plugin-scene-condition-sep">至</span>
                    <label className="voice-plugin-scene-condition-time">
                      <span>结束</span>
                      <ClockTimeInput
                        value={step.condition.end || ''}
                        onChange={(next) => onChangeCondition(stepIndex, 'end', next)}
                        disabled={disabled}
                        ariaLabel={`第 ${stepIndex + 1} 步前置条件结束时间（24 小时制 HH:MM）`}
                      />
                    </label>
                    {isOvernightClockRange(step.condition.start || '', step.condition.end || '') ? (
                      <span className="voice-plugin-scene-condition-hint">跨越午夜</span>
                    ) : null}
                  </div>
                ) : null}
              </div>
            </li>
          ))}
        </ol>
      ) : (
        <p className="field-hint">{emptyHint}</p>
      )}
    </>
  )
}

function normalizeVoiceSharedSceneAliases(raw: unknown): string[] {
  const items = Array.isArray(raw)
    ? raw.filter((item): item is string => typeof item === 'string')
    : typeof raw === 'string'
      ? raw.split(/[,，、\n]/)
      : []
  const seen = new Set<string>()
  const aliases: string[] = []
  for (const item of items) {
    const alias = item.trim()
    if (!alias || alias.length > 120) continue
    const key = normalizeVoiceSharedName(alias)
    if (!key || seen.has(key)) continue
    seen.add(key)
    aliases.push(alias)
    if (aliases.length >= 20) break
  }
  return aliases
}

function collectVoiceSharedSceneAliases(
  sceneName: string,
  draftAliases: string[],
  pendingInput: string,
  otherScenes: VoicePluginSharedScene[],
): { aliases?: string[]; error?: string } {
  const raw = [...draftAliases]
  if (pendingInput.trim()) {
    raw.push(...pendingInput.split(/[,，、\n]/))
  }
  const nameKey = normalizeVoiceSharedName(sceneName)
  const seen = new Set<string>()
  const aliases: string[] = []
  for (const value of raw) {
    const alias = value.trim()
    if (!alias) continue
    if (alias.length > 120) {
      return { error: `别名过长（最多 120 个字符）：${alias}` }
    }
    const key = normalizeVoiceSharedName(alias)
    if (!key) {
      return { error: `别名无效：${alias}` }
    }
    if (nameKey && key === nameKey) {
      return { error: '别名不能与情景模式名称相同' }
    }
    if (seen.has(key)) {
      return { error: `别名重复：${alias}` }
    }
    const conflict = otherScenes.find(
      (scene) =>
        normalizeVoiceSharedName(scene.name) === key ||
        (scene.aliases || []).some((item) => normalizeVoiceSharedName(item) === key),
    )
    if (conflict) {
      return { error: `别名「${alias}」与情景模式「${conflict.name}」的名称或别名重复` }
    }
    if (aliases.length >= 20) {
      return { error: '每个情景模式最多添加 20 个别名' }
    }
    seen.add(key)
    aliases.push(alias)
  }
  return { aliases }
}

function parseVoiceSharedScenes(raw: unknown): VoicePluginSharedScene[] {
  if (!Array.isArray(raw)) return []
  const scenes: VoicePluginSharedScene[] = []
  for (const item of raw) {
    if (!item || typeof item !== 'object') continue
    const record = item as Record<string, unknown>
    const name = typeof record.name === 'string' ? record.name.trim() : ''
    if (!name) continue
    const steps = normalizeVoiceSharedSceneSteps(record.steps)
    if (steps.length === 0) continue
    const aliases = normalizeVoiceSharedSceneAliases(record.aliases)
    const exitSteps = normalizeVoiceSharedSceneSteps(record.exit_steps)
    scenes.push({
      name,
      ...(aliases.length > 0 ? { aliases } : {}),
      steps,
      ...(exitSteps.length > 0 ? { exit_steps: exitSteps } : {}),
    })
  }
  return scenes
}

interface VoiceTestResultDisplay {
  kind: 'success' | 'error' | 'info'
  text: string
}

const DEFAULT_UPGRADE_URL = 'https://github.com/xxNull-lsk/minihomemusic/releases'

type UpgradePhase =
  | 'preparing'
  | 'checking'
  | 'downloading'
  | 'installing'
  | 'restarting'
  | 'done'
  | 'error'

interface UpgradeProgress {
  phase: UpgradePhase
  downloaded?: number
  total?: number
  percent?: number
  message?: string
  error?: string
}

function normalizeVersion(version?: string): string {
  return (version || '').trim().replace(/^v+/i, '')
}

function renderInlineMarkdown(text: string): ReactNode[] {
  const parts = text.split(/(\*\*[^*]+\*\*|`[^`]+`)/g)
  return parts.map((part, index) => {
    if (part.startsWith('**') && part.endsWith('**') && part.length > 4) {
      return <strong key={index}>{part.slice(2, -2)}</strong>
    }
    if (part.startsWith('`') && part.endsWith('`') && part.length > 2) {
      return <code key={index}>{part.slice(1, -1)}</code>
    }
    return <span key={index}>{part}</span>
  })
}

function renderChangelogContent(content: string): ReactNode[] {
  const nodes: ReactNode[] = []
  content.split(/\r?\n/).forEach((rawLine, index) => {
    const line = rawLine.trim()
    if (!line || line.startsWith('# ')) return
    if (line.startsWith('## ')) {
      nodes.push(
        <h4 className="changelog-version" key={`line-${index}`}>
          {renderInlineMarkdown(line.slice(3))}
        </h4>,
      )
      return
    }
    if (line.startsWith('### ')) {
      nodes.push(
        <h5 className="changelog-subtitle" key={`line-${index}`}>
          {renderInlineMarkdown(line.slice(4))}
        </h5>,
      )
      return
    }
    if (line.startsWith('- ') || line.startsWith('* ')) {
      nodes.push(
        <div className="changelog-item" key={`line-${index}`}>
          {renderInlineMarkdown(line.slice(2))}
        </div>,
      )
      return
    }
    nodes.push(
      <p className="changelog-paragraph" key={`line-${index}`}>
        {renderInlineMarkdown(line)}
      </p>,
    )
  })
  return nodes
}

function upgradePhaseFromState(state: UpdateState): UpgradePhase {
  switch (state) {
    case 'checking':
      return 'checking'
    case 'downloading':
      return 'downloading'
    case 'installing':
      return 'installing'
    case 'restarting':
      return 'restarting'
    case 'done':
      return 'done'
    case 'error':
      return 'error'
    case 'idle':
    default:
      return 'preparing'
  }
}

function wait(ms: number): Promise<void> {
  return new Promise((resolve) => {
    window.setTimeout(resolve, ms)
  })
}

export function SettingsView({
  settings,
  system,
  devices,
  library,
  plugins,
  auth,
  category,
  onCategoryChange,
  themeActionRequest,
  onThemeActionHandled,
  onSettingsSaved,
  onDevicesRefreshed,
  onPluginsRefresh,
  onRefreshLibrary,
  onLogout,
  onAuthUpdated,
  onSettingsReload,
  onOpenLogs,
  onToast,
}: SettingsViewProps) {
  const [form, setForm] = useState<SettingsForm>(() => formFromSettings(settings))
  const [dirty, setDirty] = useState(false)
  const [saving, setSaving] = useState(false)
  const [refreshing, setRefreshing] = useState(false)
  const [error, setError] = useState('')
  const [deviceError, setDeviceError] = useState('')
  const [ttsBusy, setTtsBusy] = useState(false)
  const [pluginUrl, setPluginUrl] = useState('')
  const [pluginBusy, setPluginBusy] = useState('')
  const [pluginError, setPluginError] = useState('')
  const [storeLoading, setStoreLoading] = useState(false)
  const [storeItems, setStoreItems] = useState<PluginStoreItem[]>([])
  const [storeLoaded, setStoreLoaded] = useState(false)
  const [variableDrafts, setVariableDrafts] = useState<Record<string, Record<string, string>>>({})
  const [voicePlugins, setVoicePlugins] = useState<VoicePluginInfo[]>([])
  const [voiceVariableDrafts, setVoiceVariableDrafts] = useState<
    Record<string, Record<string, string>>
  >({})
  const [voicePluginsLoading, setVoicePluginsLoading] = useState(false)
  const [voicePluginError, setVoicePluginError] = useState('')
  const [voicePluginBusy, setVoicePluginBusy] = useState('')
  const [voiceMissingBuiltins, setVoiceMissingBuiltins] = useState<
    VoicePluginMissingBuiltin[]
  >([])
  const [voiceUpdateChecks, setVoiceUpdateChecks] = useState<
    Record<string, VoicePluginUpdateCheck>
  >({})
  const [voiceCheckBusy, setVoiceCheckBusy] = useState<Record<string, boolean>>({})
  const voiceLoadSeqRef = useRef(0)
  const [voiceEditorMode, setVoiceEditorMode] = useState<'create' | 'edit' | null>(null)
  const [voiceEditorTarget, setVoiceEditorTarget] = useState<VoicePluginInfo | null>(null)
  const [voiceScript, setVoiceScript] = useState('')
  const [voiceFileName, setVoiceFileName] = useState('')
  const [voiceCheckUrl, setVoiceCheckUrl] = useState('')
  const [voiceEditorFileLabel, setVoiceEditorFileLabel] = useState('')
  const [voiceEditorError, setVoiceEditorError] = useState('')
  const [voiceEditorBusy, setVoiceEditorBusy] = useState(false)
  const [voiceDetailPluginId, setVoiceDetailPluginId] = useState<string | null>(null)
  const [voiceDetailTab, setVoiceDetailTab] = useState<
    'basic' | 'config' | 'commands' | 'help'
  >('basic')
  const [voiceConfigSection, setVoiceConfigSection] = useState('')
  const [voiceDevices, setVoiceDevices] = useState<VoicePluginDevice[]>([])
  const [voiceDevicesLoading, setVoiceDevicesLoading] = useState(false)
  const [voiceDevicesLoaded, setVoiceDevicesLoaded] = useState(false)
  const [voiceDevicesError, setVoiceDevicesError] = useState('')
  const [voiceDeviceFilter, setVoiceDeviceFilter] = useState('')
  const [voiceAliasDrafts, setVoiceAliasDrafts] = useState<Record<string, string>>({})
  const [voiceGroupDrafts, setVoiceGroupDrafts] = useState<VoicePluginDeviceGroup[]>([])
  const [voiceNewGroupName, setVoiceNewGroupName] = useState('')
  const [voiceNewGroupMembers, setVoiceNewGroupMembers] = useState<Record<string, boolean>>({})
  const [voiceGroupError, setVoiceGroupError] = useState('')
  const [voiceGroupSavedNotice, setVoiceGroupSavedNotice] = useState('')
  const [voiceAccessModeDraft, setVoiceAccessModeDraft] = useState<VoiceDeviceAccessMode>('all')
  const [voiceAccessSelectedDraft, setVoiceAccessSelectedDraft] = useState<
    Record<string, boolean>
  >({})
  const [voiceAccessFilter, setVoiceAccessFilter] = useState('')
  const [voiceAccessError, setVoiceAccessError] = useState('')
  const [voiceAccessSavedNotice, setVoiceAccessSavedNotice] = useState('')
  const [voiceSceneDrafts, setVoiceSceneDrafts] = useState<VoicePluginScene[]>([])
  const [voiceNewSceneName, setVoiceNewSceneName] = useState('')
  const [voiceNewSceneSteps, setVoiceNewSceneSteps] = useState<string[]>([])
  const [voiceNewSceneStepInput, setVoiceNewSceneStepInput] = useState('')
  const [voiceSceneError, setVoiceSceneError] = useState('')
  const [voiceSceneSavedNotice, setVoiceSceneSavedNotice] = useState('')
  const [voiceSharedError, setVoiceSharedError] = useState('')
  const [voiceSharedBusy, setVoiceSharedBusy] = useState('')
  const [voiceSharedGroups, setVoiceSharedGroups] = useState<VoicePluginSharedGroup[]>([])
  const [voiceSharedScenes, setVoiceSharedScenes] = useState<VoicePluginSharedScene[]>([])
  const [voiceSharedSavedGroups, setVoiceSharedSavedGroups] = useState<VoicePluginSharedGroup[]>([])
  const [voiceSharedSavedScenes, setVoiceSharedSavedScenes] = useState<VoicePluginSharedScene[]>([])
  const [voiceSharedDevices, setVoiceSharedDevices] = useState<VoiceSharedDeviceChoice[]>([])
  const [voiceSharedDevicesLoading, setVoiceSharedDevicesLoading] = useState(false)
  const [voiceSharedDevicesLoaded, setVoiceSharedDevicesLoaded] = useState(false)
  const [voiceSharedDevicesError, setVoiceSharedDevicesError] = useState('')
  const [voiceSharedDeviceFilter, setVoiceSharedDeviceFilter] = useState('')
  const [voiceSharedNewGroupName, setVoiceSharedNewGroupName] = useState('')
  const [voiceSharedNewGroupMembers, setVoiceSharedNewGroupMembers] = useState<Record<string, boolean>>({})
  const [voiceSharedGroupError, setVoiceSharedGroupError] = useState('')
  const [voiceSharedGroupSavedNotice, setVoiceSharedGroupSavedNotice] = useState('')
  const [voiceSharedSceneDialogMode, setVoiceSharedSceneDialogMode] = useState<
    'create' | 'edit' | null
  >(null)
  const [voiceSharedSceneDialogOriginalName, setVoiceSharedSceneDialogOriginalName] = useState<
    string | null
  >(null)
  const [voiceSharedSceneDraftName, setVoiceSharedSceneDraftName] = useState('')
  const [voiceSharedSceneDraftAliases, setVoiceSharedSceneDraftAliases] = useState<string[]>([])
  const [voiceSharedSceneDraftAliasInput, setVoiceSharedSceneDraftAliasInput] = useState('')
  const [voiceSharedSceneDraftSteps, setVoiceSharedSceneDraftSteps] = useState<
    VoicePluginSharedSceneStep[]
  >([])
  const [voiceSharedSceneDraftStepInput, setVoiceSharedSceneDraftStepInput] = useState('')
  const [voiceSharedSceneExitDraftSteps, setVoiceSharedSceneExitDraftSteps] = useState<
    VoicePluginSharedSceneStep[]
  >([])
  const [voiceSharedSceneExitDraftStepInput, setVoiceSharedSceneExitDraftStepInput] = useState('')
  const [voiceSharedSceneDialogError, setVoiceSharedSceneDialogError] = useState('')
  const [voiceSharedSceneDeleteTarget, setVoiceSharedSceneDeleteTarget] = useState<string | null>(
    null,
  )
  const [voiceSharedSceneError, setVoiceSharedSceneError] = useState('')
  const [voiceSharedSceneSavedNotice, setVoiceSharedSceneSavedNotice] = useState('')
  const [voiceSharedSceneExpanded, setVoiceSharedSceneExpanded] = useState<Record<string, boolean>>(
    {},
  )
  const [voiceSharedSceneTesting, setVoiceSharedSceneTesting] = useState('')
  const [voiceSharedSceneTestResult, setVoiceSharedSceneTestResult] = useState<{
    scene: string
    kind: 'success' | 'error' | 'info'
    text: string
  } | null>(null)
  const [voiceMainTab, setVoiceMainTab] = useState<'plugins' | 'shared' | 'test'>('plugins')
  const [voiceSharedSubtab, setVoiceSharedSubtab] = useState<'groups' | 'scenes'>('scenes')
  const [voiceTestQuery, setVoiceTestQuery] = useState('')
  const [voiceTestScope, setVoiceTestScope] = useState('')
  const [voiceTestBusy, setVoiceTestBusy] = useState(false)
  const [voiceTestResult, setVoiceTestResult] = useState<VoiceTestResultDisplay | null>(null)
  const [recommendBusy, setRecommendBusy] = useState('')
  const [aiTesting, setAiTesting] = useState(false)
  const [aiTestResult, setAiTestResult] = useState<{ kind: 'success' | 'error'; text: string } | null>(null)
  const [themeDialogMode, setThemeDialogMode] = useState<'create' | 'edit' | null>(null)
  const [themeDraft, setThemeDraft] = useState<AIRecommendTheme | null>(null)
  const [themeDialogError, setThemeDialogError] = useState('')
  const [themeDeleteTarget, setThemeDeleteTarget] = useState<AIRecommendTheme | null>(null)
  const [themeDeleteFolder, setThemeDeleteFolder] = useState(false)
  const [pendingFolderDeletes, setPendingFolderDeletes] = useState<Array<{ id: string; name: string }>>([])
  const [qrLoginOpen, setQrLoginOpen] = useState(false)
  const [dirPickerOpen, setDirPickerOpen] = useState(false)
  const [migrateMusicFiles, setMigrateMusicFiles] = useState(false)
  const [libraryFolders, setLibraryFolders] = useState<LocalFolderInfo[]>([])
  const [foldersLoading, setFoldersLoading] = useState(false)
  const [folderDialogMode, setFolderDialogMode] = useState<'create' | 'rename' | 'delete' | null>(null)
  const [folderDialogTarget, setFolderDialogTarget] = useState<LocalFolderInfo | null>(null)
  const [folderNameInput, setFolderNameInput] = useState('')
  const [folderBusy, setFolderBusy] = useState(false)
  const [folderError, setFolderError] = useState('')
  const [accountForm, setAccountForm] = useState(() => ({
    currentPassword: '',
    username: auth.username || '',
    newPassword: '',
    confirmPassword: '',
  }))
  const [accountUpdating, setAccountUpdating] = useState(false)
  const [accountError, setAccountError] = useState('')
  const [sessions, setSessions] = useState<AuthSessionInfo[]>([])
  const [sessionsLoading, setSessionsLoading] = useState(false)
  const [sessionsError, setSessionsError] = useState('')
  const [sessionBusy, setSessionBusy] = useState('')
  const [confirmLogoutAll, setConfirmLogoutAll] = useState(false)
  const [updateChecking, setUpdateChecking] = useState(false)
  const [updateCheckResult, setUpdateCheckResult] = useState<UpdateCheckResponse | null>(null)
  const [updateCheckError, setUpdateCheckError] = useState('')
  const [changelogOpen, setChangelogOpen] = useState(false)
  const [changelogLoading, setChangelogLoading] = useState(false)
  const [changelogError, setChangelogError] = useState('')
  const [changelogData, setChangelogData] = useState<ChangelogResponse | null>(null)
  const [upgrade, setUpgrade] = useState<UpgradeProgress | null>(null)
  const [updateManualRefresh, setUpdateManualRefresh] = useState(false)
  const [updateUploadFile, setUpdateUploadFile] = useState<File | null>(null)
  const [updateUploadBusy, setUpdateUploadBusy] = useState(false)
  const [updateUploadError, setUpdateUploadError] = useState('')
  const [logArchiveEnabled, setLogArchiveEnabled] = useState(settings.log_archive_enabled !== false)
  const [logArchiveInterval, setLogArchiveInterval] = useState(
    String(settings.log_archive_interval_days || 7),
  )
  const [logArchiveSaving, setLogArchiveSaving] = useState(false)
  const [logArchiveBusy, setLogArchiveBusy] = useState(false)
  const [logArchiveError, setLogArchiveError] = useState('')
  const [logArchives, setLogArchives] = useState<AuditArchiveInfo[]>([])
  const [logArchivesLoading, setLogArchivesLoading] = useState(false)
  const [logArchivesError, setLogArchivesError] = useState('')
  const updateUploadInputRef = useRef<HTMLInputElement | null>(null)
  const updateCheckLock = useRef(false)
  const upgradeRunRef = useRef(0)
  const upgradeActiveRef = useRef(false)
  const mountedRef = useRef(true)
  const lanAllowed = auth.lan

  const aiManagedFolderCount = useMemo(
    () => libraryFolders.filter((folder) => isAIThemeFolderName(folder.name, settings.ai_recommend_themes)).length,
    [libraryFolders, settings.ai_recommend_themes],
  )
  const localLibraryFolders = useMemo(
    () => libraryFolders.filter((folder) => !isAIThemeFolderName(folder.name, settings.ai_recommend_themes)),
    [libraryFolders, settings.ai_recommend_themes],
  )
  const musicPathChanged = form.musicPath.trim() !== (settings.music_path || '')
  const themeDeleteFolderInfo = useMemo(() => {
    if (!themeDeleteTarget) return null
    const raw = (themeDeleteTarget.directory || themeDeleteTarget.name || '')
      .replace(/\\/g, '/')
      .replace(/^\/+|\/+$/g, '')
      .trim()
    const top = raw.split('/').filter(Boolean)[0]?.trim().toLowerCase() || ''
    if (!top) return null
    return libraryFolders.find((folder) => folder.name.trim().toLowerCase() === top) || null
  }, [themeDeleteTarget, libraryFolders])
  const themeDeleteFolderEligible = useMemo(() => {
    if (!themeDeleteTarget || !themeDeleteFolderInfo) return false
    const raw = (themeDeleteTarget.directory || themeDeleteTarget.name || '')
      .replace(/\\/g, '/')
      .replace(/^\/+|\/+$/g, '')
      .trim()
    if (!raw || raw.includes('/')) return false
    const target = raw.toLowerCase()
    return !form.aiRecommendThemes.some((theme) => {
      if (theme.id === themeDeleteTarget.id) return false
      const other = (theme.directory || theme.name || '')
        .replace(/\\/g, '/')
        .replace(/^\/+|\/+$/g, '')
        .trim()
      const otherTop = other.split('/').filter(Boolean)[0]?.trim().toLowerCase() || ''
      return otherTop === target
    })
  }, [themeDeleteTarget, themeDeleteFolderInfo, form.aiRecommendThemes])

  useEffect(() => {
    if (!themeActionRequest) return
    if (themeActionRequest.type === 'create') {
      openCreateThemeDialog()
    } else if (themeActionRequest.type === 'delete') {
      const target = form.aiRecommendThemes.find((theme) => theme.id === themeActionRequest.themeId)
      if (target) openDeleteThemeDialog(target)
    }
    onThemeActionHandled?.()
    // 仅在收到新的外部操作请求时执行一次
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [themeActionRequest?.nonce])

  useEffect(() => {
    if (!dirty) setForm(formFromSettings(settings))
  }, [settings, dirty])

  useEffect(() => {
    if (devices.error) setDeviceError(devices.error)
  }, [devices.error])

  const loadLibraryFolders = useCallback(async () => {
    setFoldersLoading(true)
    try {
      const response = await api.libraryFolders()
      setLibraryFolders(response.folders || [])
    } catch {
      // 文件夹列表加载失败不影响其它设置项
    } finally {
      setFoldersLoading(false)
    }
  }, [])

  useEffect(() => {
    void loadLibraryFolders()
  }, [loadLibraryFolders, library.status.last_scan, library.status.tracks])

  useEffect(() => {
    const nextUsername = auth.username || ''
    setAccountForm((prev) => (prev.username === nextUsername ? prev : { ...prev, username: nextUsername }))
  }, [auth.username])

  const loadSessions = useCallback(async () => {
    setSessionsLoading(true)
    setSessionsError('')
    try {
      const response = await api.authSessions()
      setSessions(response.sessions || [])
    } catch (err) {
      const message = err instanceof Error ? err.message : '读取登录设备失败'
      setSessionsError(message)
      onToast('error', message)
    } finally {
      setSessionsLoading(false)
    }
    // 会话列表只需按当前分类加载，避免因回调引用变化重复请求
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  useEffect(() => {
    if (category === 'security') void loadSessions()
  }, [category, loadSessions])

  useEffect(() => {
    if (category === 'ai') void onSettingsReload()
  }, [category, onSettingsReload])

  useEffect(() => {
    setLogArchiveEnabled(settings.log_archive_enabled !== false)
    setLogArchiveInterval(String(settings.log_archive_interval_days || 7))
  }, [settings.log_archive_enabled, settings.log_archive_interval_days])

  const loadLogArchives = useCallback(async (announce = false) => {
    setLogArchivesLoading(true)
    setLogArchivesError('')
    try {
      const response = await api.auditArchives()
      setLogArchives(response.archives || [])
      if (announce) onToast('success', '归档日志列表已刷新')
    } catch (err) {
      const message = err instanceof Error ? err.message : '读取归档日志失败'
      setLogArchivesError(message)
      onToast('error', message)
    } finally {
      setLogArchivesLoading(false)
    }
    // 仅在进入日志归档分类时加载，避免父级回调变化重复请求
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  useEffect(() => {
    if (category === 'logs') void loadLogArchives()
  }, [category, loadLogArchives])

  const loadVoicePlugins = useCallback(async (announce = false) => {
    const loadSeq = ++voiceLoadSeqRef.current
    setVoicePluginsLoading(true)
    setVoicePluginError('')
    try {
      const response = await api.listVoicePlugins()
      const list = response.plugins || []
      setVoicePlugins(list)
      setVoiceMissingBuiltins(response.missing_builtins || [])
      setVoiceTestScope((prev) =>
        prev && !list.some((plugin) => plugin.id === prev) ? '' : prev,
      )
      const ids = new Set(list.map((plugin) => plugin.id))
      setVoiceUpdateChecks((prev) => {
        const next: Record<string, VoicePluginUpdateCheck> = {}
        for (const [id, check] of Object.entries(prev)) {
          if (ids.has(id)) next[id] = check
        }
        return next
      })
      setVoiceCheckBusy({})
      // 用户插件的版本需要联网检查；自动检查失败时静默处理，可用卡片上的“检查更新”重试。
      for (const plugin of list) {
        if (plugin.builtin || !plugin.update_check_url?.trim()) continue
        const pluginId = plugin.id
        setVoiceCheckBusy((prev) => ({ ...prev, [pluginId]: true }))
        void api
          .checkVoicePluginUpdate(pluginId)
          .then((result) => {
            if (voiceLoadSeqRef.current !== loadSeq) return
            setVoiceUpdateChecks((prev) => ({ ...prev, [pluginId]: result }))
          })
          .catch(() => {
            if (voiceLoadSeqRef.current !== loadSeq) return
            setVoiceUpdateChecks((prev) => {
              if (!(pluginId in prev)) return prev
              const next = { ...prev }
              delete next[pluginId]
              return next
            })
          })
          .finally(() => {
            if (voiceLoadSeqRef.current !== loadSeq) return
            setVoiceCheckBusy((prev) => {
              if (!(pluginId in prev)) return prev
              const next = { ...prev }
              delete next[pluginId]
              return next
            })
          })
      }
      if (announce) onToast('success', '语音插件列表已刷新')
    } catch (err) {
      const message = err instanceof Error ? err.message : '读取语音插件失败'
      setVoicePluginError(message)
      onToast('error', message)
    } finally {
      setVoicePluginsLoading(false)
    }
    // 列表刷新沿用当前回调，避免因父级回调变化重复请求
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  useEffect(() => {
    if (category === 'voice') void loadVoicePlugins()
  }, [category, loadVoicePlugins])

  const loadVoiceSharedConfig = useCallback(async () => {
    setVoiceSharedError('')
    try {
      const response = await api.listVoicePluginShared()
      const groups = parseVoiceSharedGroups(response.groups)
      const scenes = parseVoiceSharedScenes(response.scenes)
      setVoiceSharedGroups(groups)
      setVoiceSharedScenes(scenes)
      setVoiceSharedSavedGroups(groups)
      setVoiceSharedSavedScenes(scenes)
      setVoiceSharedSceneTestResult(null)
    } catch (err) {
      const message = err instanceof Error ? err.message : '读取跨插件语音配置失败'
      setVoiceSharedError(message)
      onToast('error', message)
    }
    // 仅按语音分类加载，避免因父级回调变化导致重复请求
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  useEffect(() => {
    if (category === 'voice') void loadVoiceSharedConfig()
  }, [category, loadVoiceSharedConfig])

  const loadVoiceSharedDevices = useCallback(
    async (announce = false) => {
      setVoiceSharedDevicesLoading(true)
      setVoiceSharedDevicesError('')
      try {
        const providers = voicePlugins.filter(
          (plugin) =>
            plugin.enabled && Boolean(plugin.config_actions?.includes('list_devices')),
        )
        if (providers.length === 0) {
          setVoiceSharedDevices([])
          setVoiceSharedDevicesLoaded(true)
          setVoiceSharedDevicesError('没有已启用且可读取设备列表的语音插件')
          return
        }
        const results = await Promise.allSettled(
          providers.map(async (plugin) => {
            const response = await api.runVoicePluginAction(plugin.id, 'list_devices')
            const list = parseVoicePluginDeviceList(response.result)
            const aliases = parseVoiceDeviceAliases(plugin.variable_values?.aliases, list)
            return list.map<VoiceSharedDeviceChoice>((device) => {
              const target = (aliases[device.entity_id] || device.name || device.entity_id).trim()
              return {
                plugin_id: plugin.id,
                plugin_name: plugin.name || plugin.id,
                entity_id: device.entity_id,
                name: device.name || device.entity_id,
                target,
                domain: device.domain || '',
                state: device.state || '',
                controllable: Boolean(device.controllable),
                key: sharedDeviceKey(plugin.id, device.entity_id),
              }
            })
          }),
        )
        const devices: VoiceSharedDeviceChoice[] = []
        const failures: string[] = []
        results.forEach((result, index) => {
          const pluginName = providers[index].name || providers[index].id
          if (result.status === 'fulfilled') {
            devices.push(...result.value)
          } else {
            const reason =
              result.reason instanceof Error ? result.reason.message : String(result.reason)
            failures.push(`${pluginName}：${reason}`)
          }
        })
        setVoiceSharedDevices(devices)
        setVoiceSharedDevicesLoaded(true)
        if (failures.length > 0) {
          setVoiceSharedDevicesError(`部分插件的设备列表读取失败：${failures.join('；')}`)
        }
        if (announce) {
          onToast(
            failures.length > 0 ? 'info' : 'success',
            failures.length > 0
              ? `已读取 ${devices.length} 个设备，部分插件失败`
              : `已读取 ${devices.length} 个跨插件设备`,
          )
        }
      } catch (err) {
        const message = err instanceof Error ? err.message : '读取跨插件设备列表失败'
        setVoiceSharedDevicesError(message)
        setVoiceSharedDevicesLoaded(true)
        onToast('error', message)
      } finally {
        setVoiceSharedDevicesLoading(false)
      }
    },
    [voicePlugins, onToast],
  )

  const voiceSharedDeviceProviderKey = voicePlugins
    .filter(
      (plugin) =>
        plugin.enabled && Boolean(plugin.config_actions?.includes('list_devices')),
    )
    .map((plugin) => plugin.id)
    .sort()
    .join('|')

  const voiceSharedProvidersRef = useRef('')

  useEffect(() => {
    if (category !== 'voice' || voiceMainTab !== 'shared' || voiceSharedSubtab !== 'groups') return
    if (voicePluginsLoading || voiceSharedDevicesLoading) return
    if (
      voiceSharedDevicesLoaded &&
      voiceSharedProvidersRef.current === voiceSharedDeviceProviderKey
    ) {
      return
    }
    voiceSharedProvidersRef.current = voiceSharedDeviceProviderKey
    void loadVoiceSharedDevices(false)
  }, [
    category,
    voiceMainTab,
    voiceSharedSubtab,
    voicePluginsLoading,
    voiceSharedDevicesLoading,
    voiceSharedDevicesLoaded,
    voiceSharedDeviceProviderKey,
    loadVoiceSharedDevices,
  ])

  const updateAccountField = (key: keyof typeof accountForm, value: string) => {
    setAccountForm((prev) => ({ ...prev, [key]: value }))
    setAccountError('')
  }

  const submitAccountUpdate = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (accountUpdating) return
    const currentPassword = accountForm.currentPassword
    if (!currentPassword) {
      setAccountError('请输入当前密码')
      return
    }
    const trimmedUsername = accountForm.username.trim()
    const usernameChanged = trimmedUsername !== (auth.username || '')
    const newPassword = accountForm.newPassword
    if (usernameChanged && (trimmedUsername.length < 2 || trimmedUsername.length > 32)) {
      setAccountError('用户名长度需为 2-32 个字符')
      return
    }
    if (newPassword || accountForm.confirmPassword) {
      if (newPassword.length < 8) {
        setAccountError('新密码至少需要 8 个字符')
        return
      }
      if (newPassword !== accountForm.confirmPassword) {
        setAccountError('两次输入的新密码不一致')
        return
      }
    }
    if (!usernameChanged && !newPassword) {
      setAccountError('请至少修改用户名或密码')
      return
    }
    setAccountUpdating(true)
    setAccountError('')
    try {
      const status = await api.updateAccount({
        current_password: currentPassword,
        ...(usernameChanged ? { username: trimmedUsername } : {}),
        ...(newPassword ? { new_password: newPassword } : {}),
      })
      onAuthUpdated(status)
      setAccountForm({
        currentPassword: '',
        username: status.username || '',
        newPassword: '',
        confirmPassword: '',
      })
      onToast('success', '账号安全信息已更新，其他设备需重新登录')
      void loadSessions()
    } catch (err) {
      const message = err instanceof Error ? err.message : '更新账号信息失败'
      setAccountError(message)
      onToast('error', message)
    } finally {
      setAccountUpdating(false)
    }
  }

  const handleRevokeSession = async (session: AuthSessionInfo) => {
    if (session.current) {
      onLogout()
      return
    }
    if (sessionBusy) return
    setSessionBusy(session.id)
    setSessionsError('')
    try {
      await api.revokeSession(session.id)
      onToast('success', '已让该设备退出登录')
      await loadSessions()
    } catch (err) {
      const message = err instanceof Error ? err.message : '退出该设备失败'
      setSessionsError(message)
      onToast('error', message)
    } finally {
      setSessionBusy('')
    }
  }

  const handleLogoutAll = async () => {
    if (sessionBusy) return
    setSessionBusy('all')
    setSessionsError('')
    try {
      await api.logoutAll()
      setConfirmLogoutAll(false)
      onToast('success', '已退出全部设备登录')
      onLogout()
    } catch (err) {
      const message = err instanceof Error ? err.message : '退出全部设备失败'
      setSessionsError(message)
      onToast('error', message)
    } finally {
      setSessionBusy('')
    }
  }

  const update = <K extends keyof SettingsForm>(key: K, value: SettingsForm[K]) => {
    setForm((prev) => ({ ...prev, [key]: value }))
    setDirty(true)
    setError('')
    setAiTestResult(null)
  }

  const selectedDevice = useMemo(
    () =>
      devices.devices.find((device) => device.did === form.deviceDid) ||
      devices.devices.find((device) => device.did === devices.selected_did) ||
      devices.devices[0],
    [devices, form.deviceDid],
  )

  const refreshDevices = async (announce: boolean) => {
    if (!auth.lan) {
      if (announce) onToast('info', '设备连接仅支持局域网使用')
      return
    }
    setRefreshing(true)
    setDeviceError('')
    try {
      const payload = await api.refreshDevices()
      onDevicesRefreshed(payload)
      setForm((prev) => ({ ...prev, deviceDid: payload.selected_did || prev.deviceDid }))
      if (announce) {
        if (payload.devices.length === 0) {
          onToast('info', '已连接，但账号下没有可用的小爱音箱')
        } else {
          onToast('success', `已发现 ${payload.devices.length} 台小爱音箱`)
        }
      }
    } catch (err) {
      const message = err instanceof Error ? err.message : '刷新设备失败'
      setDeviceError(message)
      onToast('error', message)
    } finally {
      setRefreshing(false)
    }
  }

  const handleQRAuthenticated = async () => {
    const payload = await api.refreshDevices()
    onDevicesRefreshed(payload)
    setDeviceError('')
    setForm((prev) => ({ ...prev, deviceDid: payload.selected_did || prev.deviceDid }))
    onToast(
      payload.devices.length > 0 ? 'success' : 'info',
      payload.devices.length > 0
        ? `扫码登录成功，已发现 ${payload.devices.length} 台小爱音箱`
        : '扫码登录成功，但账号下没有可用的小爱音箱',
    )
    setQrLoginOpen(false)
  }

  const save = async (
    options: {
      refresh?: boolean
      silent?: boolean
      themeOverride?: AIRecommendTheme[]
      pendingDeletes?: Array<{ id: string; name: string }>
    } = {},
  ): Promise<boolean> => {
    if (saving) return false
    setSaving(true)
    setError('')
    const themesToSave = options.themeOverride ?? form.aiRecommendThemes
    const willMigrateMusic = form.musicPath.trim() !== (settings.music_path || '') && migrateMusicFiles
    const patch: SettingsPatch = {
      account: form.account.trim(),
      hostname: form.hostname.trim(),
      music_path: form.musicPath.trim(),
      device_did: form.deviceDid,
      proxy: form.proxy.trim(),
      plugin_list_url: form.pluginListUrl.trim(),
      exclude_dirs: parseExcludes(form.excludeDirs),
      voice_enabled: form.voiceEnabled,
      voice_plugin_auto_upgrade: form.voicePluginAutoUpgrade,
      fade_enabled: form.fadeEnabled,
      playlist_start_mode: form.playlistStartMode,
      playlist_play_mode: form.playlistPlayMode,
      ai_select_enabled: form.aiSelectEnabled,
      ai_api_url: form.aiApiUrl.trim(),
      ai_model: form.aiModel.trim(),
      upgrade_url: form.upgradeUrl.trim(),
      ai_recommend_themes: themesToSave.map((theme) => ({
        ...theme,
        name: theme.name.trim(),
        keywords: theme.keywords.trim(),
        directory: theme.directory.trim(),
        schedule_time: theme.schedule_time.trim(),
        schedule_mode: theme.schedule_mode || 'daily',
        schedule_weekdays: theme.schedule_weekdays || [],
        schedule_start_date: (theme.schedule_start_date || '').trim(),
        voice_command: theme.voice_command.trim(),
      })),
    }
    if (form.password) patch.password = form.password
    if (form.aiApiKey.trim()) patch.ai_api_key = form.aiApiKey.trim()
    if (form.cookie.trim()) patch.cookie = form.cookie.trim()
    if (willMigrateMusic) patch.migrate_music_files = true
    const credentialsChanged =
      form.account.trim() !== settings.account ||
      form.password !== '' ||
      form.cookie.trim() !== ''
    try {
      const envelope = await api.updateSettings(patch)
      onSettingsSaved(envelope)
      setForm(formFromSettings(envelope.settings))
      setDirty(false)
      setMigrateMusicFiles(false)
      const folderDeletes = options.pendingDeletes ?? pendingFolderDeletes
      const deletedNames: string[] = []
      const deleteErrors: string[] = []
      if (folderDeletes.length > 0) {
        for (const item of folderDeletes) {
          try {
            await api.deleteFolderPlaylist(item.id)
            deletedNames.push(item.name)
          } catch (err) {
            deleteErrors.push(`${item.name}（${err instanceof Error ? err.message : '删除失败'}）`)
          }
        }
        setPendingFolderDeletes([])
        await loadLibraryFolders()
      }
      if (deleteErrors.length > 0) {
        onToast('error', `设置已保存，但歌单删除失败：${deleteErrors.join('；')}`)
      } else if (deletedNames.length > 0) {
        onToast('success', `设置已保存，已删除歌单「${deletedNames.join('、')}」`)
      } else if (!options.silent) {
        onToast('success', willMigrateMusic ? '设置已保存，已迁移原音乐目录文件' : '设置已保存')
      }
      if (options.refresh || credentialsChanged) {
        await refreshDevices(true)
      }
      if (category === 'voice') {
        void loadVoicePlugins()
      }
      return true
    } catch (err) {
      const message = err instanceof Error ? err.message : '保存设置失败'
      setError(message)
      onToast('error', message)
      return false
    } finally {
      setSaving(false)
    }
  }

  const handleRefreshClick = () => {
    if (dirty) {
      void save({ refresh: true })
    } else {
      void refreshDevices(true)
    }
  }

  useEffect(() => {
    mountedRef.current = true
    return () => {
      mountedRef.current = false
      upgradeRunRef.current += 1
      upgradeActiveRef.current = false
    }
  }, [])

  const handleCheckUpdate = async (manual: boolean) => {
    if (updateCheckLock.current || upgradeActiveRef.current) return
    updateCheckLock.current = true
    if (mountedRef.current) {
      setUpdateChecking(true)
      setUpdateCheckError('')
    }
    try {
      if (dirty) {
        // 自动检查不替代用户保存设置；手动点击“检查更新”时先保存当前修改。
        if (!manual) {
          if (mountedRef.current) setUpdateChecking(false)
          updateCheckLock.current = false
          return
        }
        const saved = await save({ silent: true })
        if (!saved) {
          if (mountedRef.current) setUpdateCheckError('设置保存失败，请修正后再检查更新')
          return
        }
      }
      if (manual && mountedRef.current) setUpdateCheckResult(null)
      const result = await api.checkUpdate()
      if (!mountedRef.current) return
      setUpdateCheckResult(result)
    } catch (err) {
      const message = err instanceof Error ? err.message : '检查更新失败'
      if (!mountedRef.current) return
      setUpdateCheckError(message)
      if (manual) onToast('error', message)
    } finally {
      updateCheckLock.current = false
      if (mountedRef.current) setUpdateChecking(false)
    }
  }

  const waitForRestart = async (runId: number, initialVersion: string) => {
    const startedAt = Date.now()
    let oldVersionSince: number | null = null
    let hintShown = false
    while (upgradeRunRef.current === runId && mountedRef.current) {
      let health: HealthResponse | null = null
      try {
        health = await api.health()
      } catch {
        health = null
      }
      if (upgradeRunRef.current !== runId || !mountedRef.current) return
      if (health) {
        const serverVersion = (health.version || '').trim()
        if (
          serverVersion &&
          normalizeVersion(serverVersion) !== normalizeVersion(initialVersion)
        ) {
          const nextVersion = normalizeVersion(serverVersion)
          setUpgrade({
            phase: 'done',
            message: `已升级到 v${nextVersion}，正在重新加载页面…`,
          })
          onToast('success', `已升级到 v${nextVersion}`)
          await wait(1500)
          if (upgradeRunRef.current !== runId) return
          upgradeActiveRef.current = false
          window.location.reload()
          return
        }
        if (oldVersionSince === null) oldVersionSince = Date.now()
        if (!hintShown && Date.now() - oldVersionSince >= 5000) {
          hintShown = true
          setUpdateManualRefresh(true)
          setUpgrade((prev) =>
            prev
              ? {
                  ...prev,
                  phase: 'restarting',
                  message:
                    '服务已恢复响应，但版本尚未切换（可能已自动回退到旧版本）；可刷新页面确认或查看日志。',
                }
              : prev,
          )
        }
      }
      if (Date.now() - startedAt > 90000) {
        setUpgrade((prev) => ({
          ...(prev || { phase: 'restarting' }),
          phase: 'error',
          error: '等待服务重启超时，请确认程序已启动后刷新页面。',
          message: undefined,
        }))
        upgradeActiveRef.current = false
        onToast('error', '等待服务重启超时')
        return
      }
      await wait(1000)
    }
  }

  const watchUpgrade = async (
    runId: number,
    initialStatus: UpdateStatusResponse,
    initialVersion: string,
  ) => {
    let current = initialStatus
    while (upgradeRunRef.current === runId && mountedRef.current) {
      const status = current
      setUpgrade({
        phase: upgradePhaseFromState(status.state),
        downloaded: status.downloaded,
        total: status.total,
        percent: status.percent,
        message: status.message,
        error: status.error,
      })
      if (status.state === 'idle') {
        const message = '升级失败，服务仍运行原版本或已自动回退；请刷新页面确认当前版本并查看日志。'
        setUpgrade({ phase: 'error', error: message })
        upgradeActiveRef.current = false
        onToast('error', message)
        return
      }
      if (status.state === 'error') {
        const message = status.error || status.message || '升级失败，请稍后重试'
        setUpgrade({ phase: 'error', error: message })
        upgradeActiveRef.current = false
        onToast('error', message)
        return
      }
      if (status.state === 'done') {
        const message = status.message || '升级完成，正在重新加载页面…'
        setUpgrade({ phase: 'done', message })
        onToast('success', '升级完成，正在重新加载页面')
        await wait(1500)
        if (upgradeRunRef.current !== runId) return
        upgradeActiveRef.current = false
        window.location.reload()
        return
      }
      if (status.state === 'restarting') {
        setUpgrade((prev) => ({
          ...(prev || { phase: 'restarting' }),
          phase: 'restarting',
          message: status.message || prev?.message || '正在重启服务…',
          error: undefined,
        }))
        await waitForRestart(runId, initialVersion)
        return
      }
      await wait(800)
      if (upgradeRunRef.current !== runId || !mountedRef.current) return
      try {
        current = await api.updateStatus()
      } catch {
        if (upgradeRunRef.current !== runId || !mountedRef.current) return
        setUpgrade((prev) => ({
          ...(prev || { phase: 'restarting' }),
          phase: 'restarting',
          message: '连接服务中断，等待服务重启…',
          error: undefined,
        }))
        await waitForRestart(runId, initialVersion)
        return
      }
    }
  }

  const startUpgrade = async () => {
    if (upgradeActiveRef.current || updateCheckLock.current) return
    upgradeActiveRef.current = true
    const runId = ++upgradeRunRef.current
    const initialVersion = system.version || updateCheckResult?.current_version || ''
    setUpdateCheckError('')
    setUpdateManualRefresh(false)
    setUpgrade({ phase: 'preparing', message: '正在启动升级…' })
    let current: UpdateStatusResponse
    try {
      current = await api.applyUpdate()
    } catch (err) {
      const message = err instanceof Error ? err.message : '启动升级失败'
      if (upgradeRunRef.current !== runId) return
      setUpgrade({ phase: 'error', error: message })
      upgradeActiveRef.current = false
      onToast('error', message)
      return
    }
    if (upgradeRunRef.current !== runId) return
    await watchUpgrade(runId, current, initialVersion)
  }

  const copyUpdateUrl = async (url: string) => {
    const fallbackCopy = (): boolean => {
      const textarea = document.createElement('textarea')
      textarea.value = url
      textarea.setAttribute('readonly', '')
      textarea.style.position = 'fixed'
      textarea.style.opacity = '0'
      document.body.appendChild(textarea)
      textarea.select()
      let ok = false
      try {
        ok = document.execCommand('copy')
      } catch {
        ok = false
      }
      document.body.removeChild(textarea)
      return ok
    }
    let copied = false
    if (navigator.clipboard?.writeText) {
      try {
        await navigator.clipboard.writeText(url)
        copied = true
      } catch {
        copied = false
      }
    }
    if (!copied) copied = fallbackCopy()
    onToast(copied ? 'success' : 'error', copied ? '下载地址已复制' : '复制失败，请手动复制下载地址')
  }

  const handleUploadFileNameChange = (event: ChangeEvent<HTMLInputElement>) => {
    const file = event.target.files?.[0] || null
    setUpdateUploadFile(file)
    setUpdateUploadError('')
  }

  const handleUploadUpgrade = async () => {
    if (updateUploadBusy || upgradeActiveRef.current || updateCheckLock.current) return
    if (!updateUploadFile) {
      setUpdateUploadError('请先选择升级包文件')
      return
    }
    upgradeActiveRef.current = true
    const runId = ++upgradeRunRef.current
    const initialVersion = system.version || updateCheckResult?.current_version || ''
    const checkedAsset =
      updateCheckResult?.update_available
        ? updateCheckResult.asset ||
          updateCheckResult.release?.assets?.find((item) => item.name === updateUploadFile.name)
        : undefined
    const checkedVersion = updateCheckResult?.update_available
      ? normalizeVersion(updateCheckResult.latest_version || updateCheckResult.release?.version)
      : ''
    setUpdateCheckError('')
    setUpdateUploadError('')
    setUpdateManualRefresh(false)
    setUpdateUploadBusy(true)
    setUpgrade({ phase: 'preparing', message: '正在上传升级包…' })
    let current: UpdateStatusResponse
    try {
      current = await api.uploadUpdate(
        updateUploadFile,
        checkedAsset
          ? {
              asset_name: checkedAsset.name,
              ...(checkedVersion ? { version: checkedVersion } : {}),
              ...(checkedAsset.sha256 ? { sha256: checkedAsset.sha256 } : {}),
              ...(typeof checkedAsset.size === 'number'
                ? { size: checkedAsset.size }
                : { size: updateUploadFile.size }),
            }
          : {},
      )
    } catch (err) {
      const message = err instanceof Error ? err.message : '上传升级包失败'
      if (upgradeRunRef.current !== runId) return
      setUpgrade({ phase: 'error', error: message })
      setUpdateUploadError(message)
      upgradeActiveRef.current = false
      setUpdateUploadBusy(false)
      onToast('error', message)
      return
    }
    if (upgradeRunRef.current !== runId) return
    setUpdateUploadFile(null)
    if (updateUploadInputRef.current) updateUploadInputRef.current.value = ''
    setUpdateUploadBusy(false)
    await watchUpgrade(runId, current, initialVersion)
  }

  useEffect(() => {
    if (category !== 'about') return
    void handleCheckUpdate(false)
    // 每次进入“关于”分类自动检查一次更新，避免表单变化触发重复请求
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [category])

  const runPluginAction = async (key: string, action: () => Promise<void>) => {
    if (pluginBusy) return
    setPluginBusy(key)
    setPluginError('')
    try {
      await action()
      await onPluginsRefresh()
    } catch (err) {
      const message = err instanceof Error ? err.message : '插件操作失败'
      setPluginError(message)
      onToast('error', message)
    } finally {
      setPluginBusy('')
    }
  }

  const handleInstallDirect = () => {
    const url = pluginUrl.trim()
    if (!url) return
    void runPluginAction(`install:${url}`, async () => {
      await api.installPlugin(url)
      setPluginUrl('')
      onToast('success', '插件已安装并启用')
    })
  }

  const handleUploadPlugin = (event: ChangeEvent<HTMLInputElement>) => {
    const input = event.currentTarget
    const file = input.files?.[0]
    input.value = ''
    if (!file) return
    void runPluginAction(`upload:${file.name}`, async () => {
      await api.uploadPlugin(file)
      onToast('success', `插件「${file.name}」已上传并启用`)
    })
  }

  const handleLoadStore = async () => {
    if (storeLoading) return
    setStoreLoading(true)
    setPluginError('')
    try {
      const response = await api.fetchPluginStore(form.pluginListUrl.trim() || undefined)
      setStoreItems(response.plugins || [])
      setStoreLoaded(true)
    } catch (err) {
      const message = err instanceof Error ? err.message : '获取插件列表失败'
      setPluginError(message)
      onToast('error', message)
    } finally {
      setStoreLoading(false)
    }
  }

  const handleInstallFromStore = (item: PluginStoreItem) => {
    void runPluginAction(`store:${item.url}`, async () => {
      await api.installPlugin(item.url)
      setStoreItems((prev) =>
        prev.map((entry) => (entry.url === item.url ? { ...entry, installed: true } : entry)),
      )
      onToast('success', `插件「${item.name}」已${item.installed ? '更新' : '安装'}`)
    })
  }

  const handleTogglePlugin = (plugin: PluginInfo, enabled: boolean) => {
    void runPluginAction(`toggle:${plugin.id}`, async () => {
      await api.togglePlugin(plugin.id, enabled)
    })
  }

  const handleUpdatePlugin = (plugin: PluginInfo) => {
    void runPluginAction(`update:${plugin.id}`, async () => {
      await api.updatePlugin(plugin.id)
      onToast('success', `插件「${plugin.name}」已更新`)
    })
  }

  const handleRemovePlugin = (plugin: PluginInfo) => {
    if (!window.confirm(`确定移除插件「${plugin.name}」吗？`)) return
    void runPluginAction(`remove:${plugin.id}`, async () => {
      await api.removePlugin(plugin.id)
      onToast('success', `插件「${plugin.name}」已移除`)
    })
  }

  const handleMovePlugin = (plugin: PluginInfo, direction: -1 | 1) => {
    const index = plugins.findIndex((item) => item.id === plugin.id)
    const target = index + direction
    if (index < 0 || target < 0 || target >= plugins.length) return
    const ids = plugins.map((item) => item.id)
    const [moved] = ids.splice(index, 1)
    ids.splice(target, 0, moved)
    void runPluginAction(`order:${plugin.id}`, async () => {
      await api.reorderPlugins(ids)
    })
  }

  const pluginVariableValue = (plugin: PluginInfo, key: string) => {
    const draft = variableDrafts[plugin.id]
    if (draft && key in draft) return draft[key]
    return plugin.variable_values?.[key] || ''
  }

  const handlePluginVariableChange = (plugin: PluginInfo, key: string, value: string) => {
    setVariableDrafts((prev) => ({
      ...prev,
      [plugin.id]: { ...(prev[plugin.id] || {}), [key]: value },
    }))
  }

  const handleSavePluginVariables = (plugin: PluginInfo) => {
    const values: Record<string, string> = {}
    for (const variable of plugin.variables || []) {
      values[variable.key] = pluginVariableValue(plugin, variable.key)
    }
    void runPluginAction(`vars:${plugin.id}`, async () => {
      await api.savePluginVariables(plugin.id, values)
      setVariableDrafts((prev) => {
        const next = { ...prev }
        delete next[plugin.id]
        return next
      })
      onToast('success', `插件「${plugin.name}」配置已保存`)
    })
  }

  const runVoicePluginAction = async (key: string, action: () => Promise<void>) => {
    if (voicePluginBusy) return
    setVoicePluginBusy(key)
    setVoicePluginError('')
    try {
      await action()
      await loadVoicePlugins()
    } catch (err) {
      const message = err instanceof Error ? err.message : '语音插件操作失败'
      setVoicePluginError(message)
      onToast('error', message)
    } finally {
      setVoicePluginBusy('')
    }
  }

  const voicePluginVariableValue = (plugin: VoicePluginInfo, key: string) => {
    const draft = voiceVariableDrafts[plugin.id]
    if (draft && key in draft) return draft[key]
    return plugin.variable_values?.[key] || ''
  }

  const handleVoicePluginVariableChange = (
    plugin: VoicePluginInfo,
    key: string,
    value: string,
  ) => {
    setVoiceVariableDrafts((prev) => ({
      ...prev,
      [plugin.id]: { ...(prev[plugin.id] || {}), [key]: value },
    }))
  }

  const handleSaveVoicePluginVariables = (plugin: VoicePluginInfo) => {
    // 保留未在 userVariables 中声明的配置（例如设备列表保存的 aliases）。
    const values: Record<string, string> = { ...(plugin.variable_values || {}) }
    for (const variable of plugin.variables || []) {
      values[variable.key] = voicePluginVariableValue(plugin, variable.key)
    }
    void runVoicePluginAction(`vars:${plugin.id}`, async () => {
      await api.saveVoicePluginVariables(plugin.id, values)
      setVoiceVariableDrafts((prev) => {
        const next = { ...prev }
        delete next[plugin.id]
        return next
      })
      onToast('success', `语音插件「${plugin.name}」配置已保存`)
    })
  }

  const handleToggleVoicePlugin = (plugin: VoicePluginInfo, enabled: boolean) => {
    void runVoicePluginAction(`toggle:${plugin.id}`, async () => {
      await api.toggleVoicePlugin(plugin.id, enabled)
      onToast('success', `语音插件「${plugin.name}」已${enabled ? '启用' : '停用'}`)
    })
  }

  const handleCheckVoicePluginUpdate = async (plugin: VoicePluginInfo) => {
    if (!plugin.update_check_url?.trim() || voiceCheckBusy[plugin.id]) return
    setVoiceCheckBusy((prev) => ({ ...prev, [plugin.id]: true }))
    try {
      const result = await api.checkVoicePluginUpdate(plugin.id)
      setVoiceUpdateChecks((prev) => ({ ...prev, [plugin.id]: result }))
      if (result.update_available) {
        onToast(
          'info',
          `「${plugin.name}」发现新版本${result.latest_version ? ` v${result.latest_version}` : ''}`,
        )
      } else {
        onToast('success', `「${plugin.name}」已是最新版本`)
      }
    } catch (err) {
      onToast('error', err instanceof Error ? err.message : '检查更新失败')
    } finally {
      setVoiceCheckBusy((prev) => {
        if (!(plugin.id in prev)) return prev
        const next = { ...prev }
        delete next[plugin.id]
        return next
      })
    }
  }

  const handleUpgradeVoicePlugin = (plugin: VoicePluginInfo) => {
    void runVoicePluginAction(`upgrade:${plugin.id}`, async () => {
      const result = await api.upgradeVoicePlugin(plugin.id)
      const upgraded = result.plugin
      setVoiceUpdateChecks((prev) => {
        if (!(plugin.id in prev)) return prev
        const next = { ...prev }
        delete next[plugin.id]
        return next
      })
      const versionLabel = upgraded?.version ? `v${upgraded.version}` : '最新版本'
      onToast(
        'success',
        `语音插件「${upgraded?.name || plugin.name}」已升级到 ${versionLabel}`,
      )
    })
  }

  const handleRestoreVoiceBuiltin = (id?: string) => {
    const key = id ? `restore:${id}` : 'restore:all'
    void runVoicePluginAction(key, async () => {
      const result = await api.restoreVoiceBuiltin(id)
      const restored = result.plugins || (result.plugin ? [result.plugin] : [])
      const names = restored.map((plugin) => plugin.name || plugin.id)
      onToast(
        'success',
        names.length > 0
          ? `已恢复内置语音插件：${names.join('、')}`
          : '没有需要恢复的内置语音插件',
      )
    })
  }

  const handleRemoveVoicePlugin = (plugin: VoicePluginInfo) => {
    if (!window.confirm(`确定删除语音插件「${plugin.name}」吗？`)) return
    void runVoicePluginAction(`remove:${plugin.id}`, async () => {
      await api.removeVoicePlugin(plugin.id)
      if (voiceEditorTarget?.id === plugin.id) {
        setVoiceEditorMode(null)
        setVoiceEditorTarget(null)
        setVoiceEditorError('')
      }
      if (voiceDetailPluginId === plugin.id) {
        setVoiceDetailPluginId(null)
      }
      setVoiceVariableDrafts((prev) => {
        const next = { ...prev }
        delete next[plugin.id]
        return next
      })
      setVoiceUpdateChecks((prev) => {
        if (!(plugin.id in prev)) return prev
        const next = { ...prev }
        delete next[plugin.id]
        return next
      })
      onToast('success', `语音插件「${plugin.name}」已删除`)
    })
  }

  const handleUploadVoicePlugin = (event: ChangeEvent<HTMLInputElement>) => {
    const input = event.currentTarget
    const file = input.files?.[0]
    input.value = ''
    if (!file) return
    void runVoicePluginAction(`upload:${file.name}`, async () => {
      const result = await api.uploadVoicePlugin(file)
      onToast('success', `语音插件「${result.plugin?.name || file.name}」已上传`)
    })
  }

  const openCreateVoicePlugin = () => {
    setVoiceEditorMode('create')
    setVoiceEditorTarget(null)
    setVoiceScript('')
    setVoiceFileName('')
    setVoiceCheckUrl('')
    setVoiceEditorFileLabel('')
    setVoiceEditorError('')
  }

  const loadVoicePluginDevices = useCallback(async (plugin: VoicePluginInfo) => {
    setVoiceDevicesLoading(true)
    setVoiceDevicesError('')
    try {
      const response = await api.runVoicePluginAction(plugin.id, 'list_devices')
      const list = parseVoicePluginDeviceList(response.result)
      setVoiceDevices(list)
      setVoiceAliasDrafts(parseVoiceDeviceAliases(plugin.variable_values?.aliases, list))
      setVoiceGroupDrafts(parseVoiceDeviceGroups(plugin.variable_values?.groups))
      setVoiceNewGroupName('')
      setVoiceNewGroupMembers({})
      setVoiceGroupError('')
      setVoiceGroupSavedNotice('')
      setVoiceSceneDrafts(parseVoicePluginScenes(plugin.variable_values?.scenes))
      setVoiceNewSceneName('')
      setVoiceNewSceneSteps([])
      setVoiceNewSceneStepInput('')
      setVoiceSceneError('')
      setVoiceSceneSavedNotice('')
      setVoiceAccessModeDraft(
        parseVoiceDeviceAccessMode(plugin.variable_values?.[VOICE_DEVICE_ACCESS_MODE_KEY]),
      )
      const selectedAccess: Record<string, boolean> = {}
      for (const id of parseVoiceDeviceAccessList(
        plugin.variable_values?.[VOICE_DEVICE_ACCESS_LIST_KEY],
      )) {
        selectedAccess[id] = true
      }
      setVoiceAccessSelectedDraft(selectedAccess)
      setVoiceAccessFilter('')
      setVoiceAccessError('')
      setVoiceAccessSavedNotice('')
      setVoiceDeviceFilter('')
      setVoiceDevicesLoaded(true)
    } catch (err) {
      const vendorName = isNexhomeVoicePlugin(plugin) ? 'NEXHOME' : 'Home Assistant'
      const message = err instanceof Error ? err.message : `读取 ${vendorName} 设备列表失败`
      setVoiceDevices([])
      setVoiceAliasDrafts({})
      // 设备列表读取失败时仍保留已配置的设备组与情景模式，避免场景配置依赖设备加载。
      setVoiceGroupDrafts(parseVoiceDeviceGroups(plugin.variable_values?.groups))
      setVoiceNewGroupName('')
      setVoiceNewGroupMembers({})
      setVoiceGroupError('')
      setVoiceGroupSavedNotice('')
      setVoiceSceneDrafts(parseVoicePluginScenes(plugin.variable_values?.scenes))
      setVoiceNewSceneName('')
      setVoiceNewSceneSteps([])
      setVoiceNewSceneStepInput('')
      setVoiceSceneError('')
      setVoiceSceneSavedNotice('')
      setVoiceAccessModeDraft(
        parseVoiceDeviceAccessMode(plugin.variable_values?.[VOICE_DEVICE_ACCESS_MODE_KEY]),
      )
      const selectedAccess: Record<string, boolean> = {}
      for (const id of parseVoiceDeviceAccessList(
        plugin.variable_values?.[VOICE_DEVICE_ACCESS_LIST_KEY],
      )) {
        selectedAccess[id] = true
      }
      setVoiceAccessSelectedDraft(selectedAccess)
      setVoiceAccessFilter('')
      setVoiceAccessError('')
      setVoiceAccessSavedNotice('')
      setVoiceDevicesLoaded(false)
      setVoiceDevicesError(message)
    } finally {
      setVoiceDevicesLoading(false)
    }
  }, [])

  const handleSaveVoicePluginAliases = (plugin: VoicePluginInfo) => {
    const aliasMap: Record<string, string> = {}
    for (const device of voiceDevices) {
      const alias = (voiceAliasDrafts[device.entity_id] || '').trim()
      if (alias) aliasMap[device.entity_id] = alias
    }
    const values: Record<string, string> = { ...(plugin.variable_values || {}) }
    for (const variable of plugin.variables || []) {
      values[variable.key] = plugin.variable_values?.[variable.key] || ''
    }
    values.aliases = JSON.stringify(aliasMap)
    void runVoicePluginAction(`aliases:${plugin.id}`, async () => {
      await api.saveVoicePluginVariables(plugin.id, values)
      setVoiceAliasDrafts(aliasMap)
      setVoiceVariableDrafts((prev) => {
        const draft = prev[plugin.id]
        if (!draft || !('aliases' in draft)) return prev
        const nextDraft = { ...draft }
        delete nextDraft.aliases
        const next = { ...prev }
        if (Object.keys(nextDraft).length === 0) {
          delete next[plugin.id]
        } else {
          next[plugin.id] = nextDraft
        }
        return next
      })
      onToast('success', `语音插件「${plugin.name}」设备别名已保存`)
    })
  }

  const handleAddVoiceGroup = () => {
    const name = voiceNewGroupName.trim()
    if (!name) {
      setVoiceGroupError('请填写设备组名称')
      return
    }
    const memberIds = voiceDevices
      .map((device) => device.entity_id)
      .filter((entityId) => voiceNewGroupMembers[entityId])
    const extraIds = Object.keys(voiceNewGroupMembers).filter(
      (entityId) => voiceNewGroupMembers[entityId] && !memberIds.includes(entityId),
    )
    const entityIds = normalizeVoiceGroupMemberList([...memberIds, ...extraIds])
    if (entityIds.length === 0) {
      setVoiceGroupError('请至少选择一个设备加入设备组')
      return
    }
    setVoiceGroupDrafts((prev) => {
      const next = prev.filter((group) => group.name !== name)
      next.push({ name, entity_ids: entityIds })
      return next
    })
    setVoiceNewGroupName('')
    setVoiceNewGroupMembers({})
    setVoiceGroupError('')
    setVoiceGroupSavedNotice('')
    onToast('success', `已添加设备组「${name}」，记得点击“保存设备组”`)
  }

  const handleRemoveVoiceGroup = (name: string) => {
    setVoiceGroupDrafts((prev) => prev.filter((group) => group.name !== name))
    setVoiceGroupError('')
    setVoiceGroupSavedNotice('')
  }

  const handleSaveVoicePluginGroups = (plugin: VoicePluginInfo) => {
    const groupMap = serializeVoiceDeviceGroups(voiceGroupDrafts)
    const canonicalGroups: VoicePluginDeviceGroup[] = Object.entries(groupMap).map(
      ([name, entityIds]) => ({ name, entity_ids: entityIds }),
    )
    const values: Record<string, string> = { ...(plugin.variable_values || {}) }
    for (const variable of plugin.variables || []) {
      values[variable.key] = plugin.variable_values?.[variable.key] || ''
    }
    values.groups = JSON.stringify(groupMap)
    void runVoicePluginAction(`groups:${plugin.id}`, async () => {
      await api.saveVoicePluginVariables(plugin.id, values)
      setVoiceGroupDrafts(canonicalGroups)
      setVoiceVariableDrafts((prev) => {
        const draft = prev[plugin.id]
        if (!draft || !('groups' in draft)) return prev
        const nextDraft = { ...draft }
        delete nextDraft.groups
        const next = { ...prev }
        if (Object.keys(nextDraft).length === 0) {
          delete next[plugin.id]
        } else {
          next[plugin.id] = nextDraft
        }
        return next
      })
      onToast('success', `语音插件「${plugin.name}」设备组已保存`)
      setVoiceGroupSavedNotice(`已保存 ${canonicalGroups.length} 个设备组`)
    })
  }

  const handleRemoveVoiceScene = (name: string) => {
    setVoiceSceneDrafts((prev) => prev.filter((scene) => scene.name !== name))
    setVoiceSceneError('')
    setVoiceSceneSavedNotice('')
  }

  const handleEditVoiceSceneStep = (sceneName: string, stepIndex: number, value: string) => {
    setVoiceSceneDrafts((prev) =>
      prev.map((scene) => {
        if (scene.name !== sceneName) return scene
        const steps = scene.steps.map((step, index) => (index === stepIndex ? value : step))
        return { ...scene, steps }
      }),
    )
    setVoiceSceneError('')
    setVoiceSceneSavedNotice('')
  }

  const handleRemoveVoiceSceneStep = (sceneName: string, stepIndex: number) => {
    setVoiceSceneDrafts((prev) =>
      prev.map((scene) =>
        scene.name === sceneName
          ? { ...scene, steps: scene.steps.filter((_, index) => index !== stepIndex) }
          : scene,
      ),
    )
    setVoiceSceneError('')
    setVoiceSceneSavedNotice('')
  }

  const handleMoveVoiceSceneStep = (sceneName: string, stepIndex: number, delta: number) => {
    setVoiceSceneDrafts((prev) =>
      prev.map((scene) => {
        if (scene.name !== sceneName) return scene
        const targetIndex = stepIndex + delta
        if (targetIndex < 0 || targetIndex >= scene.steps.length) return scene
        const steps = [...scene.steps]
        ;[steps[stepIndex], steps[targetIndex]] = [steps[targetIndex], steps[stepIndex]]
        return { ...scene, steps }
      }),
    )
    setVoiceSceneError('')
    setVoiceSceneSavedNotice('')
  }

  const handleAddVoiceSceneDraftStep = () => {
    const step = voiceNewSceneStepInput.trim()
    if (!step) {
      setVoiceSceneError('请填写语音指令步骤')
      return
    }
    setVoiceNewSceneSteps((prev) => [...prev, step])
    setVoiceNewSceneStepInput('')
    setVoiceSceneError('')
  }

  const handleEditVoiceSceneDraftStep = (stepIndex: number, value: string) => {
    setVoiceNewSceneSteps((prev) =>
      prev.map((step, index) => (index === stepIndex ? value : step)),
    )
    setVoiceSceneError('')
  }

  const handleMoveVoiceSceneDraftStep = (stepIndex: number, delta: number) => {
    setVoiceNewSceneSteps((prev) => {
      const targetIndex = stepIndex + delta
      if (targetIndex < 0 || targetIndex >= prev.length) return prev
      const next = [...prev]
      ;[next[stepIndex], next[targetIndex]] = [next[targetIndex], next[stepIndex]]
      return next
    })
    setVoiceSceneError('')
  }

  const handleRemoveVoiceSceneDraftStep = (stepIndex: number) => {
    setVoiceNewSceneSteps((prev) => prev.filter((_, index) => index !== stepIndex))
    setVoiceSceneError('')
  }

  const handleAddVoiceScene = () => {
    const name = voiceNewSceneName.trim()
    if (!name) {
      setVoiceSceneError('请填写情景模式名称')
      return
    }
    if (voiceNewSceneSteps.some((step) => !step.trim())) {
      setVoiceSceneError('情景模式步骤不能为空，请填写或移除空白步骤')
      return
    }
    const steps = normalizeVoiceSceneSteps(voiceNewSceneSteps)
    if (steps.length === 0) {
      setVoiceSceneError('请至少添加一个语音指令步骤')
      return
    }
    setVoiceSceneDrafts((prev) => {
      const next = prev.filter((scene) => scene.name !== name)
      next.push({ name, steps })
      return next
    })
    setVoiceNewSceneName('')
    setVoiceNewSceneSteps([])
    setVoiceNewSceneStepInput('')
    setVoiceSceneError('')
    setVoiceSceneSavedNotice('')
    onToast('success', `已添加情景模式「${name}」，记得点击“保存情景模式”`)
  }

  const handleSaveVoicePluginScenes = (plugin: VoicePluginInfo) => {
    if (voiceNewSceneSteps.some((step) => !step.trim())) {
      setVoiceSceneError('情景模式步骤不能为空，请填写或移除空白步骤')
      return
    }
    const pendingName = voiceNewSceneName.trim()
    const pendingStepInput = voiceNewSceneStepInput.trim()
    let pendingSteps = normalizeVoiceSceneSteps(voiceNewSceneSteps)
    if (pendingStepInput) {
      pendingSteps = normalizeVoiceSceneSteps([...pendingSteps, pendingStepInput])
    }
    let sceneDrafts = voiceSceneDrafts
    if (pendingName || pendingSteps.length > 0) {
      if (!pendingName) {
        setVoiceSceneError('请填写情景模式名称')
        return
      }
      if (pendingSteps.length === 0) {
        setVoiceSceneError('请至少添加一个语音指令步骤')
        return
      }
      sceneDrafts = [
        ...voiceSceneDrafts.filter((scene) => scene.name.trim() !== pendingName),
        { name: pendingName, steps: pendingSteps },
      ]
    }
    for (const scene of sceneDrafts) {
      const name = scene.name.trim()
      if (!name) {
        setVoiceSceneError('存在未命名情景模式，请删除该情景后再保存')
        return
      }
      if (scene.steps.length === 0) {
        setVoiceSceneError(`情景模式「${name}」没有语音指令步骤，请添加或删除该情景后再保存`)
        return
      }
      if (scene.steps.some((step) => !step.trim())) {
        setVoiceSceneError(`情景模式「${name}」存在空白步骤，请填写或删除后再保存`)
        return
      }
    }
    const sceneMap = serializeVoicePluginScenes(sceneDrafts)
    const canonicalScenes: VoicePluginScene[] = Object.entries(sceneMap).map(
      ([name, steps]) => ({ name, steps }),
    )
    const values: Record<string, string> = { ...(plugin.variable_values || {}) }
    for (const variable of plugin.variables || []) {
      values[variable.key] = plugin.variable_values?.[variable.key] || ''
    }
    values.scenes = JSON.stringify(sceneMap)
    setVoiceSceneError('')
    void runVoicePluginAction(`scenes:${plugin.id}`, async () => {
      await api.saveVoicePluginVariables(plugin.id, values)
      setVoiceSceneDrafts(canonicalScenes)
      setVoiceNewSceneName('')
      setVoiceNewSceneSteps([])
      setVoiceNewSceneStepInput('')
      setVoiceVariableDrafts((prev) => {
        const draft = prev[plugin.id]
        if (!draft || !('scenes' in draft)) return prev
        const nextDraft = { ...draft }
        delete nextDraft.scenes
        const next = { ...prev }
        if (Object.keys(nextDraft).length === 0) {
          delete next[plugin.id]
        } else {
          next[plugin.id] = nextDraft
        }
        return next
      })
      onToast('success', `语音插件「${plugin.name}」情景模式已保存`)
      setVoiceSceneSavedNotice(`已保存 ${canonicalScenes.length} 个情景模式`)
    })
  }

  const handleAddVoiceSharedGroup = () => {
    const name = voiceSharedNewGroupName.trim()
    if (!name) {
      setVoiceSharedGroupError('请填写设备组名称')
      return
    }
    const devices: VoicePluginSharedDevice[] = enabledVoiceSharedDevices
      .filter((device) => voiceSharedNewGroupMembers[device.key])
      .map((device) => ({
        plugin_id: device.plugin_id,
        plugin_name: device.plugin_name,
        entity_id: device.entity_id,
        name: device.name || device.entity_id,
        target: device.target || device.name || device.entity_id,
        domain: device.domain || '',
      }))
    if (devices.length === 0) {
      setVoiceSharedGroupError('请至少选择一个设备')
      return
    }
    setVoiceSharedGroups((prev) => {
      const next = prev.filter((group) => group.name.trim() !== name)
      next.push({ name, devices })
      return next
    })
    setVoiceSharedNewGroupName('')
    setVoiceSharedNewGroupMembers({})
    setVoiceSharedGroupError('')
    setVoiceSharedGroupSavedNotice('')
    onToast('success', `已添加跨插件设备组「${name}」，记得点击“保存设备组”`)
  }

  const handleRemoveVoiceSharedGroup = (name: string) => {
    setVoiceSharedGroups((prev) => prev.filter((group) => group.name !== name))
    setVoiceSharedGroupError('')
    setVoiceSharedGroupSavedNotice('')
  }

  const handleSaveVoiceSharedGroups = () => {
    if (voiceSharedBusy) return
    const groups = voiceSharedGroups.map((group) => ({
      name: group.name.trim(),
      devices: group.devices.map((device) => ({
        plugin_id: device.plugin_id.trim(),
        plugin_name: (device.plugin_name || '').trim(),
        entity_id: device.entity_id.trim(),
        name: (device.name || '').trim(),
        target: (device.target || '').trim(),
        domain: (device.domain || '').trim(),
      })),
    }))
    if (groups.some((group) => !group.name)) {
      setVoiceSharedGroupError('存在未命名设备组，请删除该组后再保存')
      return
    }
    if (groups.some((group) => group.devices.length === 0)) {
      setVoiceSharedGroupError('存在没有设备的设备组，请删除该组后再保存')
      return
    }
    const payload: VoicePluginSharedConfig = { groups, scenes: voiceSharedSavedScenes }
    setVoiceSharedGroupError('')
    setVoiceSharedBusy('groups')
    void (async () => {
      try {
        const response = await api.saveVoicePluginShared(payload)
        const savedGroups = parseVoiceSharedGroups(response.groups)
        const savedScenes = parseVoiceSharedScenes(response.scenes)
        setVoiceSharedGroups(savedGroups)
        setVoiceSharedSavedGroups(savedGroups)
        setVoiceSharedSavedScenes(savedScenes)
        setVoiceSharedGroupSavedNotice(`已保存 ${savedGroups.length} 个跨插件设备组`)
        onToast('success', '跨插件设备组已保存')
      } catch (err) {
        const message = err instanceof Error ? err.message : '保存跨插件设备组失败'
        setVoiceSharedGroupError(message)
        onToast('error', message)
      } finally {
        setVoiceSharedBusy('')
      }
    })()
  }

  const cloneSceneSteps = (steps?: VoicePluginSharedSceneStep[]): VoicePluginSharedSceneStep[] =>
    (steps || []).map((step) => ({
      command: step.command,
      ...(step.condition ? { condition: { ...step.condition } } : {}),
    }))

  const resetVoiceSharedSceneDialog = () => {
    setVoiceSharedSceneDialogMode(null)
    setVoiceSharedSceneDialogOriginalName(null)
    setVoiceSharedSceneDraftName('')
    setVoiceSharedSceneDraftAliases([])
    setVoiceSharedSceneDraftAliasInput('')
    setVoiceSharedSceneDraftSteps([])
    setVoiceSharedSceneDraftStepInput('')
    setVoiceSharedSceneExitDraftSteps([])
    setVoiceSharedSceneExitDraftStepInput('')
    setVoiceSharedSceneDialogError('')
  }

  const openCreateVoiceSharedSceneDialog = () => {
    setVoiceSharedSceneDialogMode('create')
    setVoiceSharedSceneDialogOriginalName(null)
    setVoiceSharedSceneDraftName('')
    setVoiceSharedSceneDraftAliases([])
    setVoiceSharedSceneDraftAliasInput('')
    setVoiceSharedSceneDraftSteps([])
    setVoiceSharedSceneDraftStepInput('')
    setVoiceSharedSceneExitDraftSteps([])
    setVoiceSharedSceneExitDraftStepInput('')
    setVoiceSharedSceneDialogError('')
    setVoiceSharedSceneError('')
    setVoiceSharedSceneSavedNotice('')
    setVoiceSharedSceneTestResult(null)
  }

  const openEditVoiceSharedSceneDialog = (scene: VoicePluginSharedScene) => {
    setVoiceSharedSceneDialogMode('edit')
    setVoiceSharedSceneDialogOriginalName(scene.name)
    setVoiceSharedSceneDraftName(scene.name)
    setVoiceSharedSceneDraftAliases([...(scene.aliases || [])])
    setVoiceSharedSceneDraftAliasInput('')
    setVoiceSharedSceneDraftSteps(cloneSceneSteps(scene.steps))
    setVoiceSharedSceneDraftStepInput('')
    setVoiceSharedSceneExitDraftSteps(cloneSceneSteps(scene.exit_steps))
    setVoiceSharedSceneExitDraftStepInput('')
    setVoiceSharedSceneDialogError('')
    setVoiceSharedSceneError('')
    setVoiceSharedSceneSavedNotice('')
    setVoiceSharedSceneTestResult(null)
  }

  const closeVoiceSharedSceneDialog = () => {
    if (voiceSharedBusy) return
    resetVoiceSharedSceneDialog()
  }

  const handleAddVoiceSharedSceneDraftStep = () => {
    const step = voiceSharedSceneDraftStepInput.trim()
    if (!step) {
      setVoiceSharedSceneDialogError('请填写语音指令步骤')
      return
    }
    setVoiceSharedSceneDraftSteps((prev) => [...prev, { command: step }])
    setVoiceSharedSceneDraftStepInput('')
    setVoiceSharedSceneDialogError('')
  }

  const handleEditVoiceSharedSceneDraftStep = (stepIndex: number, value: string) => {
    setVoiceSharedSceneDraftSteps((prev) =>
      updateVoiceSharedSceneStepCommand(prev, stepIndex, value),
    )
    setVoiceSharedSceneDialogError('')
  }

  const handleToggleVoiceSharedSceneDraftStepCondition = (
    stepIndex: number,
    enabled: boolean,
  ) => {
    setVoiceSharedSceneDraftSteps((prev) =>
      toggleVoiceSharedSceneStepCondition(prev, stepIndex, enabled),
    )
    setVoiceSharedSceneDialogError('')
  }

  const handleEditVoiceSharedSceneDraftStepCondition = (
    stepIndex: number,
    field: 'start' | 'end',
    value: string,
  ) => {
    setVoiceSharedSceneDraftSteps((prev) =>
      updateVoiceSharedSceneStepCondition(prev, stepIndex, field, value),
    )
    setVoiceSharedSceneDialogError('')
  }

  const handleMoveVoiceSharedSceneDraftStep = (stepIndex: number, delta: number) => {
    setVoiceSharedSceneDraftSteps((prev) => moveVoiceSharedSceneStep(prev, stepIndex, delta))
    setVoiceSharedSceneDialogError('')
  }

  const handleRemoveVoiceSharedSceneDraftStep = (stepIndex: number) => {
    setVoiceSharedSceneDraftSteps((prev) => removeVoiceSharedSceneStep(prev, stepIndex))
    setVoiceSharedSceneDialogError('')
  }

  const handleAddVoiceSharedSceneDraftAlias = () => {
    const raw = voiceSharedSceneDraftAliasInput.trim()
    if (!raw) {
      setVoiceSharedSceneDialogError('请填写情景模式别名')
      return
    }
    const editingOriginal =
      voiceSharedSceneDialogMode === 'edit' ? voiceSharedSceneDialogOriginalName : null
    const otherScenes = voiceSharedScenes.filter((scene) => scene.name !== editingOriginal)
    const parts = raw.split(/[,，、\n]/)
    const result = collectVoiceSharedSceneAliases(
      voiceSharedSceneDraftName.trim(),
      [...voiceSharedSceneDraftAliases, ...parts],
      '',
      otherScenes,
    )
    if (result.error) {
      setVoiceSharedSceneDialogError(result.error)
      return
    }
    setVoiceSharedSceneDraftAliases(result.aliases || [])
    setVoiceSharedSceneDraftAliasInput('')
    setVoiceSharedSceneDialogError('')
  }

  const handleRemoveVoiceSharedSceneDraftAlias = (aliasIndex: number) => {
    setVoiceSharedSceneDraftAliases((prev) => prev.filter((_, index) => index !== aliasIndex))
    setVoiceSharedSceneDialogError('')
  }

  const handleAddVoiceSharedSceneExitDraftStep = () => {
    const step = voiceSharedSceneExitDraftStepInput.trim()
    if (!step) {
      setVoiceSharedSceneDialogError('请填写退出动作步骤')
      return
    }
    setVoiceSharedSceneExitDraftSteps((prev) => [...prev, { command: step }])
    setVoiceSharedSceneExitDraftStepInput('')
    setVoiceSharedSceneDialogError('')
  }

  const handleEditVoiceSharedSceneExitDraftStep = (stepIndex: number, value: string) => {
    setVoiceSharedSceneExitDraftSteps((prev) =>
      updateVoiceSharedSceneStepCommand(prev, stepIndex, value),
    )
    setVoiceSharedSceneDialogError('')
  }

  const handleToggleVoiceSharedSceneExitDraftStepCondition = (
    stepIndex: number,
    enabled: boolean,
  ) => {
    setVoiceSharedSceneExitDraftSteps((prev) =>
      toggleVoiceSharedSceneStepCondition(prev, stepIndex, enabled),
    )
    setVoiceSharedSceneDialogError('')
  }

  const handleEditVoiceSharedSceneExitDraftStepCondition = (
    stepIndex: number,
    field: 'start' | 'end',
    value: string,
  ) => {
    setVoiceSharedSceneExitDraftSteps((prev) =>
      updateVoiceSharedSceneStepCondition(prev, stepIndex, field, value),
    )
    setVoiceSharedSceneDialogError('')
  }

  const handleMoveVoiceSharedSceneExitDraftStep = (stepIndex: number, delta: number) => {
    setVoiceSharedSceneExitDraftSteps((prev) => moveVoiceSharedSceneStep(prev, stepIndex, delta))
    setVoiceSharedSceneDialogError('')
  }

  const handleRemoveVoiceSharedSceneExitDraftStep = (stepIndex: number) => {
    setVoiceSharedSceneExitDraftSteps((prev) => removeVoiceSharedSceneStep(prev, stepIndex))
    setVoiceSharedSceneDialogError('')
  }

  const saveVoiceSharedScenes = async (
    scenes: VoicePluginSharedScene[],
    messages: { fromDialog: boolean; savedNotice: string; toast: string },
  ): Promise<boolean> => {
    if (voiceSharedBusy) return false
    setVoiceSharedSceneError('')
    if (messages.fromDialog) setVoiceSharedSceneDialogError('')
    setVoiceSharedBusy('scenes')
    try {
      const payload: VoicePluginSharedConfig = {
        groups: voiceSharedSavedGroups,
        scenes: scenes.map((scene) => {
          const aliases = normalizeVoiceSharedSceneAliases(scene.aliases || [])
          const exitSteps = normalizeVoiceSharedSceneSteps(scene.exit_steps || [])
          return {
            name: scene.name.trim(),
            ...(aliases.length > 0 ? { aliases } : {}),
            steps: normalizeVoiceSharedSceneSteps(scene.steps),
            ...(exitSteps.length > 0 ? { exit_steps: exitSteps } : {}),
          }
        }),
      }
      const response = await api.saveVoicePluginShared(payload)
      const savedGroups = parseVoiceSharedGroups(response.groups)
      const savedScenes = parseVoiceSharedScenes(response.scenes)
      setVoiceSharedSavedGroups(savedGroups)
      setVoiceSharedScenes(savedScenes)
      setVoiceSharedSavedScenes(savedScenes)
      setVoiceSharedSceneSavedNotice(messages.savedNotice)
      onToast('success', messages.toast)
      return true
    } catch (err) {
      const message = err instanceof Error ? err.message : '保存跨插件情景模式失败'
      if (messages.fromDialog) {
        setVoiceSharedSceneDialogError(message)
      } else {
        setVoiceSharedSceneError(message)
      }
      onToast('error', message)
      return false
    } finally {
      setVoiceSharedBusy('')
    }
  }

  const handleSaveVoiceSharedSceneDialog = () => {
    if (voiceSharedBusy || !voiceSharedSceneDialogMode) return
    const name = voiceSharedSceneDraftName.trim()
    if (!name) {
      setVoiceSharedSceneDialogError('请填写情景模式名称')
      return
    }
    const mainResult = collectVoiceSharedSceneDraftSteps(
      voiceSharedSceneDraftSteps,
      voiceSharedSceneDraftStepInput,
      false,
    )
    if (mainResult.error) {
      setVoiceSharedSceneDialogError(mainResult.error)
      return
    }
    const normalizedSteps = mainResult.steps || []
    if (normalizedSteps.length === 0) {
      setVoiceSharedSceneDialogError('请至少添加一个语音指令步骤')
      return
    }
    const exitResult = collectVoiceSharedSceneDraftSteps(
      voiceSharedSceneExitDraftSteps,
      voiceSharedSceneExitDraftStepInput,
      true,
    )
    if (exitResult.error) {
      setVoiceSharedSceneDialogError(exitResult.error)
      return
    }
    const normalizedExitSteps = exitResult.steps || []
    const editingOriginal =
      voiceSharedSceneDialogMode === 'edit' ? voiceSharedSceneDialogOriginalName : null
    const otherScenes = voiceSharedScenes.filter((scene) => scene.name !== editingOriginal)
    const aliasResult = collectVoiceSharedSceneAliases(
      name,
      voiceSharedSceneDraftAliases,
      voiceSharedSceneDraftAliasInput,
      otherScenes,
    )
    if (aliasResult.error) {
      setVoiceSharedSceneDialogError(aliasResult.error)
      return
    }
    const normalizedAliases = aliasResult.aliases || []
    const nameKey = normalizeVoiceSharedName(name)
    const duplicate = otherScenes.some(
      (scene) =>
        normalizeVoiceSharedName(scene.name) === nameKey ||
        (scene.aliases || []).some((alias) => normalizeVoiceSharedName(alias) === nameKey),
    )
    if (duplicate) {
      setVoiceSharedSceneDialogError('已存在同名情景模式或与其他情景模式的别名重复，请更换名称')
      return
    }
    const sceneDraft: VoicePluginSharedScene = {
      name,
      ...(normalizedAliases.length > 0 ? { aliases: normalizedAliases } : {}),
      steps: normalizedSteps,
      ...(normalizedExitSteps.length > 0 ? { exit_steps: normalizedExitSteps } : {}),
    }
    let nextScenes: VoicePluginSharedScene[]
    if (editingOriginal !== null) {
      let replaced = false
      nextScenes = voiceSharedScenes.map((scene) => {
        if (scene.name !== editingOriginal) return scene
        replaced = true
        return sceneDraft
      })
      if (!replaced) nextScenes = [...nextScenes, sceneDraft]
    } else {
      nextScenes = [...voiceSharedScenes, sceneDraft]
    }
    void (async () => {
      const ok = await saveVoiceSharedScenes(nextScenes, {
        fromDialog: true,
        savedNotice:
          editingOriginal !== null
            ? `已更新跨插件情景模式「${name}」`
            : `已添加跨插件情景模式「${name}」`,
        toast: editingOriginal !== null ? '跨插件情景模式已更新' : '跨插件情景模式已添加',
      })
      if (ok) resetVoiceSharedSceneDialog()
    })()
  }

  const handleRequestRemoveVoiceSharedScene = (name: string) => {
    if (voiceSharedBusy) return
    setVoiceSharedSceneError('')
    setVoiceSharedSceneDeleteTarget(name)
  }

  const closeVoiceSharedSceneDeleteDialog = () => {
    if (voiceSharedBusy) return
    setVoiceSharedSceneDeleteTarget(null)
  }

  const handleConfirmRemoveVoiceSharedScene = () => {
    const target = voiceSharedSceneDeleteTarget
    if (!target || voiceSharedBusy) return
    const nextScenes = voiceSharedScenes.filter((scene) => scene.name !== target)
    void (async () => {
      const ok = await saveVoiceSharedScenes(nextScenes, {
        fromDialog: false,
        savedNotice: `已删除跨插件情景模式「${target}」`,
        toast: '跨插件情景模式已删除',
      })
      if (ok) {
        setVoiceSharedSceneDeleteTarget(null)
        setVoiceSharedSceneTestResult(null)
      }
    })()
  }

  const toggleVoiceSharedSceneExpanded = (name: string) => {
    setVoiceSharedSceneExpanded((prev) => ({ ...prev, [name]: !prev[name] }))
  }

  const handleTestVoiceSharedScene = async (scene: VoicePluginSharedScene) => {
    if (voiceSharedSceneTesting) return
    setVoiceSharedSceneTesting(scene.name)
    setVoiceSharedSceneTestResult(null)
    try {
      const result = await api.testVoicePlugin(scene.name)
      if (result.error) {
        setVoiceSharedSceneTestResult({
          scene: scene.name,
          kind: 'error',
          text: `执行失败：${result.error}`,
        })
      } else if (!result.matched) {
        setVoiceSharedSceneTestResult({
          scene: scene.name,
          kind: 'info',
          text: result.hint || '没有匹配到该情景模式，请确认已启用相关语音插件',
        })
      } else {
        const output =
          result.result !== undefined && result.result !== ''
            ? result.result
            : '已触发（无返回内容）'
        setVoiceSharedSceneTestResult({ scene: scene.name, kind: 'success', text: output })
      }
    } catch (err) {
      const message = err instanceof Error ? err.message : '测试跨插件情景模式失败'
      setVoiceSharedSceneTestResult({
        scene: scene.name,
        kind: 'error',
        text: `执行失败：${message}`,
      })
    } finally {
      setVoiceSharedSceneTesting('')
    }
  }

  const openVoicePluginDetail = (plugin: VoicePluginInfo) => {
    const hasConfig = Boolean(plugin.variables?.length || plugin.config_actions?.length)
    setVoiceDetailPluginId(plugin.id)
    setVoiceDetailTab(hasConfig ? 'config' : 'basic')
    setVoiceConfigSection('')
    setVoicePluginError('')
    setVoiceDevices([])
    setVoiceDevicesLoaded(false)
    setVoiceDevicesError('')
    setVoiceDeviceFilter('')
    setVoiceAliasDrafts({})
    setVoiceGroupDrafts([])
    setVoiceNewGroupName('')
    setVoiceNewGroupMembers({})
    setVoiceGroupError('')
    setVoiceGroupSavedNotice('')
    setVoiceAccessModeDraft(
      parseVoiceDeviceAccessMode(plugin.variable_values?.[VOICE_DEVICE_ACCESS_MODE_KEY]),
    )
    const selectedAccess: Record<string, boolean> = {}
    for (const id of parseVoiceDeviceAccessList(
      plugin.variable_values?.[VOICE_DEVICE_ACCESS_LIST_KEY],
    )) {
      selectedAccess[id] = true
    }
    setVoiceAccessSelectedDraft(selectedAccess)
    setVoiceAccessFilter('')
    setVoiceAccessError('')
    setVoiceAccessSavedNotice('')
    setVoiceSceneDrafts([])
    setVoiceNewSceneName('')
    setVoiceNewSceneSteps([])
    setVoiceNewSceneStepInput('')
    setVoiceSceneError('')
    setVoiceSceneSavedNotice('')
  }

  const closeVoicePluginDetail = () => {
    if (voicePluginBusy) return
    setVoiceDetailPluginId(null)
    setVoiceConfigSection('')
    setVoiceDevices([])
    setVoiceDevicesLoaded(false)
    setVoiceDevicesError('')
    setVoiceDeviceFilter('')
    setVoiceAliasDrafts({})
    setVoiceGroupDrafts([])
    setVoiceNewGroupName('')
    setVoiceNewGroupMembers({})
    setVoiceGroupError('')
    setVoiceGroupSavedNotice('')
    setVoiceAccessModeDraft('all')
    setVoiceAccessSelectedDraft({})
    setVoiceAccessFilter('')
    setVoiceAccessError('')
    setVoiceAccessSavedNotice('')
    setVoiceSceneDrafts([])
    setVoiceNewSceneName('')
    setVoiceNewSceneSteps([])
    setVoiceNewSceneStepInput('')
    setVoiceSceneError('')
    setVoiceSceneSavedNotice('')
  }

  const handleSaveVoiceAccess = (plugin: VoicePluginInfo) => {
    if (voicePluginBusy) return
    const mode = voiceAccessModeDraft
    const ids = Object.keys(voiceAccessSelectedDraft).filter(
      (id) => voiceAccessSelectedDraft[id],
    )
    if (mode !== 'all' && ids.length === 0) {
      setVoiceAccessError('请至少选择一个设备；不限制时请选择“不限制（允许所有设备）”')
      return
    }
    const values: Record<string, string> = { ...(plugin.variable_values || {}) }
    values[VOICE_DEVICE_ACCESS_MODE_KEY] = mode === 'all' ? '' : mode
    values[VOICE_DEVICE_ACCESS_LIST_KEY] = mode === 'all' ? '' : JSON.stringify(ids)
    setVoiceAccessError('')
    setVoiceAccessSavedNotice('')
    void runVoicePluginAction(`access:${plugin.id}`, async () => {
      await api.saveVoicePluginVariables(plugin.id, values)
      setVoiceAccessSavedNotice(
        mode === 'all'
          ? '已保存：不限制设备（全部设备允许通过语音指令操作）'
          : mode === 'whitelist'
            ? `已保存白名单（${ids.length} 个设备）`
            : `已保存黑名单（${ids.length} 个设备）`,
      )
      onToast('success', '设备访问控制已保存')
    })
  }

  const openEditVoicePlugin = (plugin: VoicePluginInfo) => {
    setVoiceDetailPluginId(null)
    setVoiceEditorMode('edit')
    setVoiceEditorTarget(plugin)
    setVoiceScript(plugin.script || '')
    setVoiceFileName(plugin.file_name || '')
    setVoiceCheckUrl(plugin.update_check_url || '')
    setVoiceEditorFileLabel(plugin.file_name || '')
    setVoiceEditorError('')
  }

  const closeVoicePluginDialog = () => {
    if (voiceEditorBusy) return
    setVoiceEditorMode(null)
    setVoiceEditorTarget(null)
    setVoiceEditorError('')
    setVoiceEditorFileLabel('')
    setVoiceCheckUrl('')
  }

  const handleVoiceEditorFile = async (event: ChangeEvent<HTMLInputElement>) => {
    const input = event.currentTarget
    const file = input.files?.[0]
    input.value = ''
    if (!file) return
    try {
      const text = await file.text()
      setVoiceScript(text)
      setVoiceEditorFileLabel(file.name)
      setVoiceFileName((prev) =>
        voiceEditorMode === 'create' || !prev.trim() ? file.name : prev,
      )
      setVoiceEditorError('')
    } catch {
      setVoiceEditorError('读取插件文件失败，请确认文件为文本格式')
    }
  }

  const fillVoiceExample = () => {
    setVoiceScript(VOICE_PLUGIN_EXAMPLE)
    setVoiceEditorError('')
  }

  const saveVoicePluginDialog = async () => {
    if (!voiceEditorMode || voiceEditorBusy) return
    if (!voiceScript.trim()) {
      setVoiceEditorError('请填写或上传语音插件')
      return
    }
    const wasEdit = voiceEditorMode === 'edit'
    const target = voiceEditorTarget
    setVoiceEditorBusy(true)
    setVoiceEditorError('')
    try {
      const result = await api.saveVoicePlugin({
        ...(wasEdit && target ? { id: target.id } : {}),
        file_name: voiceFileName.trim() || undefined,
        script: voiceScript,
        ...(wasEdit && target?.builtin ? {} : { update_check_url: voiceCheckUrl.trim() }),
        ...(wasEdit && target ? { enabled: target.enabled } : {}),
      })
      const name = result.plugin?.name || target?.name || '语音插件'
      setVoiceEditorMode(null)
      setVoiceEditorTarget(null)
      setVoiceEditorError('')
      setVoiceEditorFileLabel('')
      setVoiceCheckUrl('')
      onToast('success', wasEdit ? `语音插件「${name}」已保存` : `语音插件「${name}」已创建`)
      await loadVoicePlugins()
    } catch (err) {
      setVoiceEditorError(err instanceof Error ? err.message : '保存语音插件失败')
    } finally {
      setVoiceEditorBusy(false)
    }
  }

  const handleTestVoicePlugin = async () => {
    if (voiceTestBusy) return
    const query = voiceTestQuery.trim()
    if (!query) {
      setVoiceTestResult({ kind: 'error', text: '请输入要测试的语音口令' })
      return
    }
    setVoiceTestBusy(true)
    setVoiceTestResult(null)
    try {
      const result: VoicePluginTestResponse = await api.testVoicePlugin(
        query,
        voiceTestScope || undefined,
      )
      if (result.error) {
        setVoiceTestResult({ kind: 'error', text: `执行失败：${result.error}` })
      } else if (!result.matched) {
        setVoiceTestResult({
          kind: 'info',
          text: result.hint || '没有匹配的已启用语音插件',
        })
      } else {
        const pluginName = result.plugin_name || result.plugin_id || '语音插件'
        const matchedPlugin = voicePlugins.find((plugin) => plugin.id === result.plugin_id)
        const matchedCommand = matchedPlugin?.commands?.find(
          (command) => command.id === result.command_id,
        )
        const command = result.command_id
          ? ` · ${matchedCommand?.description || `指令 ${result.command_id}`}`
          : ''
        const output =
          result.result !== undefined && result.result !== ''
            ? `返回：${result.result}`
            : '已执行（无返回内容）'
        const hint = result.hint ? ` · ${result.hint}` : ''
        setVoiceTestResult({
          kind: 'success',
          text: `插件「${pluginName}」${command} ${output}${hint}`,
        })
      }
    } catch (err) {
      const message = err instanceof Error ? err.message : '测试语音指令失败'
      setVoiceTestResult({ kind: 'error', text: message })
    } finally {
      setVoiceTestBusy(false)
    }
  }

  const loadSystemChangelog = async () => {
    if (changelogLoading) return
    setChangelogLoading(true)
    setChangelogError('')
    try {
      const result = await api.systemChangelog()
      setChangelogData(result)
      setChangelogOpen(true)
    } catch (err) {
      const message = err instanceof Error ? err.message : '读取更新记录失败'
      setChangelogError(message)
      setChangelogOpen(true)
    } finally {
      setChangelogLoading(false)
    }
  }

  const toggleSystemChangelog = () => {
    if (changelogOpen) {
      setChangelogOpen(false)
      return
    }
    if (changelogData) {
      setChangelogOpen(true)
      return
    }
    void loadSystemChangelog()
  }

  const enabledPluginCount = plugins.filter((plugin) => plugin.enabled).length
  const enabledVoicePluginCount = voicePlugins.filter((plugin) => plugin.enabled).length
  const voiceDetailPlugin = voiceDetailPluginId
    ? voicePlugins.find((plugin) => plugin.id === voiceDetailPluginId) || null
    : null
  const voiceDetailCanListDevices = Boolean(
    voiceDetailPlugin?.config_actions?.includes('list_devices'),
  )
  const voiceDetailSupportsAccess = Boolean(
    voiceDetailPlugin &&
      voiceDetailCanListDevices &&
      BUILTIN_VOICE_ACCESS_PLUGIN_IDS.has(voiceDetailPlugin.id),
  )
  const voiceDetailVendorName = isNexhomeVoicePlugin(voiceDetailPlugin)
    ? 'NEXHOME'
    : 'Home Assistant'
  const voiceDetailConnectionKey = voiceDetailPlugin
    ? JSON.stringify(
        Object.entries(voiceDetailPlugin.variable_values || {})
          .filter(
            ([key]) =>
              key !== 'aliases' &&
              key !== 'groups' &&
              key !== 'scenes' &&
              key !== VOICE_DEVICE_ACCESS_MODE_KEY &&
              key !== VOICE_DEVICE_ACCESS_LIST_KEY,
          )
          .sort(([a], [b]) => a.localeCompare(b)),
      )
    : ''

  useEffect(() => {
    if (!voiceDetailPlugin || !voiceDetailCanListDevices) return
    void loadVoicePluginDevices(voiceDetailPlugin)
    // 连接变量（如地址、令牌、SN）保存后会自动重新加载设备列表；插件列表刷新不重复请求
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [voiceDetailPluginId, voiceDetailCanListDevices, voiceDetailConnectionKey])

  const voiceDetailConfigVariables = (voiceDetailPlugin?.variables || []).filter(
    (variable) =>
      !(
        voiceDetailCanListDevices &&
        (variable.key === 'aliases' || variable.key === 'groups' || variable.key === 'scenes')
      ),
  )
  const voiceDetailVariableGroups: Array<{
    name: string
    variables: typeof voiceDetailConfigVariables
  }> = []
  for (const variable of voiceDetailConfigVariables) {
    const groupName = (variable.group || '').trim()
    let group = voiceDetailVariableGroups.find((item) => item.name === groupName)
    if (!group) {
      group = { name: groupName, variables: [] }
      voiceDetailVariableGroups.push(group)
    }
    group.variables.push(variable)
  }
  const voiceConfigSubtabs: Array<{ key: string; label: string }> = voiceDetailVariableGroups.map(
    (group) => ({
      key: `vars:${group.name || 'default'}`,
      label: group.name || '基本配置',
    }),
  )
  if (voiceDetailCanListDevices) {
    voiceConfigSubtabs.push(
      {
        key: 'devices',
        label: voiceDevicesLoaded
          ? `设备与别名（${voiceDevices.length}）`
          : '设备与别名',
      },
      { key: 'groups', label: `设备组（${voiceGroupDrafts.length}）` },
      { key: 'scenes', label: `情景模式（${voiceSceneDrafts.length}）` },
    )
  }
  if (voiceDetailSupportsAccess) {
    voiceConfigSubtabs.push({ key: 'access', label: '访问控制' })
  }
  const activeConfigSection = voiceConfigSubtabs.some(
    (tab) => tab.key === voiceConfigSection,
  )
    ? voiceConfigSection
    : (voiceConfigSubtabs[0]?.key ?? '')
  const activeVariableGroup =
    activeConfigSection.startsWith('vars:')
      ? voiceDetailVariableGroups.find(
          (group) => `vars:${group.name || 'default'}` === activeConfigSection,
        ) || null
      : null
  const voiceDeviceKeyword = voiceDeviceFilter.trim().toLowerCase()
  const filteredVoiceDevices = voiceDeviceKeyword
    ? voiceDevices.filter((device) => {
        const alias = voiceAliasDrafts[device.entity_id] || ''
        return [device.name, device.entity_id, device.domain, device.state, alias].some((value) =>
          String(value || '').toLowerCase().includes(voiceDeviceKeyword),
        )
      })
    : voiceDevices
  const voiceDetailAliases = parseVoiceDeviceAliases(
    voiceDetailPlugin?.variable_values?.aliases,
    voiceDevices,
  )
  const voiceAccessKeyword = voiceAccessFilter.trim().toLowerCase()
  const filteredVoiceAccessDevices = voiceAccessKeyword
    ? voiceDevices.filter((device) => {
        const alias =
          voiceAliasDrafts[device.entity_id] || voiceDetailAliases[device.entity_id] || ''
        return [device.name, device.entity_id, device.domain, device.state, alias].some((value) =>
          String(value || '').toLowerCase().includes(voiceAccessKeyword),
        )
      })
    : voiceDevices
  const voiceAccessSelectedCount = Object.keys(voiceAccessSelectedDraft).filter(
    (id) => voiceAccessSelectedDraft[id],
  ).length
  const enabledVoicePluginIds = new Set(
    voicePlugins.filter((plugin) => plugin.enabled).map((plugin) => plugin.id),
  )
  const enabledVoiceSharedDevices = voiceSharedDevices.filter((device) =>
    enabledVoicePluginIds.has(device.plugin_id),
  )
  const voiceSharedDeviceKeyword = voiceSharedDeviceFilter.trim().toLowerCase()
  const filteredVoiceSharedDevices = voiceSharedDeviceKeyword
    ? enabledVoiceSharedDevices.filter((device) =>
        [
          device.name,
          device.entity_id,
          device.domain,
          device.state,
          device.target,
          device.plugin_name,
        ].some((value) =>
          String(value || '').toLowerCase().includes(voiceSharedDeviceKeyword),
        ),
      )
    : enabledVoiceSharedDevices

  const handleTestAI = async () => {
    if (aiTesting) return
    setAiTesting(true)
    setAiTestResult(null)
    try {
      const result = await api.testAI({
        ai_api_url: form.aiApiUrl.trim(),
        ai_api_key: form.aiApiKey.trim(),
        ai_model: form.aiModel.trim(),
      })
      const parts = [result.message || '连接成功']
      if (result.model) parts.push(`模型：${result.model}`)
      if (typeof result.latency_ms === 'number') parts.push(`${result.latency_ms}ms`)
      if (result.reply) parts.push(`回复：${result.reply}`)
      setAiTestResult({ kind: 'success', text: parts.join(' · ') })
      onToast('success', 'AI 配置检测成功')
    } catch (err) {
      const message = err instanceof Error ? err.message : 'AI 配置检测失败'
      setAiTestResult({ kind: 'error', text: message })
      onToast('error', message)
    } finally {
      setAiTesting(false)
    }
  }

  const openCreateThemeDialog = () => {
    const index = form.aiRecommendThemes.length + 1
    const name = `主题${index}`
    setThemeDraft({
      id: `theme-${Date.now().toString(36)}${Math.random().toString(36).slice(2, 6)}`,
      name,
      keywords: '',
      directory: name,
      schedule_time: '08:00',
      schedule_mode: 'daily',
      schedule_weekdays: [1, 3, 5],
      schedule_interval_days: 2,
      schedule_start_date: localDateInputValue(),
      voice_command: `刷新本地${name}`,
      count: 8,
      schedule_enabled: true,
    })
    setThemeDialogError('')
    setThemeDialogMode('create')
  }

  const openEditThemeDialog = (theme: AIRecommendTheme) => {
    setThemeDraft({
      ...theme,
      schedule_mode: theme.schedule_mode || 'daily',
      schedule_weekdays: theme.schedule_weekdays?.length ? theme.schedule_weekdays : [1, 3, 5],
      schedule_interval_days: theme.schedule_interval_days || 2,
      schedule_start_date: theme.schedule_start_date || localDateInputValue(),
    })
    setThemeDialogError('')
    setThemeDialogMode('edit')
  }

  const closeThemeDialog = () => {
    setThemeDialogMode(null)
    setThemeDraft(null)
    setThemeDialogError('')
  }

  const updateThemeDraft = <K extends keyof AIRecommendTheme>(key: K, value: AIRecommendTheme[K]) => {
    setThemeDraft((prev) => {
      if (!prev) return prev
      const next = { ...prev, [key]: value }
      if (key === 'name' && typeof value === 'string') {
        // 主题名称、下载目录和语音唤醒命令保持联动，修改名称时同步更新。
        next.directory = value
        next.voice_command = `刷新本地${value}`
      }
      return next
    })
    setThemeDialogError('')
  }

  const toggleThemeWeekday = (day: number) => {
    setThemeDraft((prev) => {
      if (!prev) return prev
      const current = prev.schedule_weekdays || []
      const nextDays = current.includes(day)
        ? current.filter((item) => item !== day)
        : [...current, day].sort((a, b) => a - b)
      return { ...prev, schedule_weekdays: nextDays }
    })
    setThemeDialogError('')
  }

  const saveThemeDialog = () => {
    if (!themeDraft || !themeDialogMode) return
    const name = themeDraft.name.trim()
    if (!name) {
      setThemeDialogError('请填写主题名称')
      return
    }
    const directory = themeDraft.directory.trim() || name
    const voiceCommand = themeDraft.voice_command.trim() || `刷新本地${name}`
    const scheduleMode: ThemeScheduleMode = themeDraft.schedule_mode || 'daily'
    const scheduleWeekdays = Array.from(new Set(themeDraft.schedule_weekdays || [])).sort((a, b) => a - b)
    const scheduleIntervalDays = Number(themeDraft.schedule_interval_days)
    const scheduleStartDate = (themeDraft.schedule_start_date || '').trim()
    if (scheduleMode === 'weekdays' && scheduleWeekdays.length === 0) {
      setThemeDialogError('请至少选择一个定时星期')
      return
    }
    if (
      scheduleMode === 'interval' &&
      (!Number.isInteger(scheduleIntervalDays) || scheduleIntervalDays < 1 || scheduleIntervalDays > 365)
    ) {
      setThemeDialogError('间隔天数需为 1-365 的整数')
      return
    }
    if (scheduleMode === 'interval' && scheduleStartDate === '') {
      setThemeDialogError('请选择间隔定时的开始日期')
      return
    }
    const duplicate = form.aiRecommendThemes.some(
      (theme) =>
        !(themeDialogMode === 'edit' && theme.id === themeDraft.id) &&
        theme.name.trim().toLowerCase() === name.toLowerCase(),
    )
    if (duplicate) {
      setThemeDialogError('已存在同名主题，请更换主题名称')
      return
    }
    const duplicateDir = form.aiRecommendThemes.some(
      (theme) =>
        !(themeDialogMode === 'edit' && theme.id === themeDraft.id) &&
        theme.directory.trim().toLowerCase() === directory.toLowerCase(),
    )
    if (duplicateDir) {
      setThemeDialogError('下载目录与其他主题重复，请更换下载目录')
      return
    }
    const duplicateVoice = form.aiRecommendThemes.some(
      (theme) =>
        !(themeDialogMode === 'edit' && theme.id === themeDraft.id) &&
        theme.voice_command.trim().toLowerCase() === voiceCommand.toLowerCase(),
    )
    if (duplicateVoice) {
      setThemeDialogError('语音唤醒命令与其他主题重复，请更换')
      return
    }
    const cleaned: AIRecommendTheme = {
      ...themeDraft,
      name,
      directory,
      voice_command: voiceCommand,
      keywords: themeDraft.keywords.trim(),
      schedule_time: themeDraft.schedule_time.trim() || '08:00',
      schedule_mode: scheduleMode,
      schedule_weekdays: scheduleWeekdays,
      schedule_interval_days:
        Number.isInteger(scheduleIntervalDays) && scheduleIntervalDays >= 1 ? scheduleIntervalDays : 2,
      schedule_start_date: scheduleStartDate,
      count: themeDraft.count || 8,
    }
    const nextThemes =
      themeDialogMode === 'create'
        ? [...form.aiRecommendThemes, cleaned]
        : form.aiRecommendThemes.map((theme) => (theme.id === cleaned.id ? cleaned : theme))
    setForm((prev) => ({
      ...prev,
      aiRecommendThemes: nextThemes,
    }))
    setDirty(true)
    setError('')
    closeThemeDialog()
    void save({ themeOverride: nextThemes })
  }

  const openDeleteThemeDialog = (theme: AIRecommendTheme) => {
    setThemeDeleteTarget(theme)
    setThemeDeleteFolder(false)
  }

  const closeDeleteThemeDialog = () => {
    setThemeDeleteTarget(null)
    setThemeDeleteFolder(false)
  }

  const confirmDeleteTheme = () => {
    const target = themeDeleteTarget
    if (!target) return
    const nextThemes = form.aiRecommendThemes.filter((theme) => theme.id !== target.id)
    setForm((prev) => ({
      ...prev,
      aiRecommendThemes: nextThemes,
    }))
    let nextPending = pendingFolderDeletes
    if (themeDeleteFolder && themeDeleteFolderEligible && themeDeleteFolderInfo) {
      nextPending = pendingFolderDeletes.some((item) => item.id === themeDeleteFolderInfo.id)
        ? pendingFolderDeletes
        : [...pendingFolderDeletes, { id: themeDeleteFolderInfo.id, name: themeDeleteFolderInfo.name }]
      setPendingFolderDeletes(nextPending)
    }
    setDirty(true)
    setError('')
    closeDeleteThemeDialog()
    void save({ themeOverride: nextThemes, pendingDeletes: nextPending })
  }

  const openCreateFolderDialog = () => {
    setFolderDialogMode('create')
    setFolderDialogTarget(null)
    setFolderNameInput('')
    setFolderError('')
  }

  const openRenameFolderDialog = (folder: LocalFolderInfo) => {
    setFolderDialogMode('rename')
    setFolderDialogTarget(folder)
    setFolderNameInput(folder.name)
    setFolderError('')
  }

  const openDeleteFolderDialog = (folder: LocalFolderInfo) => {
    setFolderDialogMode('delete')
    setFolderDialogTarget(folder)
    setFolderNameInput('')
    setFolderError('')
  }

  const closeFolderDialog = () => {
    if (folderBusy) return
    setFolderDialogMode(null)
    setFolderDialogTarget(null)
    setFolderError('')
  }

  const submitFolderDialog = async () => {
    if (!folderDialogMode || folderBusy) return
    setFolderBusy(true)
    setFolderError('')
    try {
      if (folderDialogMode === 'create') {
        const name = folderNameInput.trim()
        if (!name) throw new Error('请输入文件夹歌单名称')
        const result = await api.createFolderPlaylist(name)
        onToast('success', `文件夹歌单「${result.playlist.name}」已创建`)
      } else if (folderDialogMode === 'rename') {
        if (!folderDialogTarget) return
        const name = folderNameInput.trim()
        if (!name) throw new Error('请输入新的文件夹歌单名称')
        await api.renameFolderPlaylist(folderDialogTarget.id, name)
        onToast('success', `文件夹歌单已重命名为「${name}」`)
      } else if (folderDialogMode === 'delete') {
        if (!folderDialogTarget) return
        await api.deleteFolderPlaylist(folderDialogTarget.id)
        onToast('success', `文件夹歌单「${folderDialogTarget.name}」已删除`)
      }
      setFolderDialogMode(null)
      setFolderDialogTarget(null)
      await loadLibraryFolders()
    } catch (err) {
      setFolderError(err instanceof Error ? err.message : '文件夹歌单操作失败')
    } finally {
      setFolderBusy(false)
    }
  }

  const handleRefreshRecommend = async (themeId?: string) => {
    if (recommendBusy || saving) return
    const busyKey = themeId || 'all'
    setRecommendBusy(busyKey)
    try {
      // Newly created/edited themes must be persisted before the backend can
      // look them up by ID, so save dirty settings automatically first.
      if (dirty) {
        const saved = await save({ silent: true })
        if (!saved) return
      }
      const result = await api.refreshSmartRecommendations(themeId)
      await onSettingsReload()
      onToast(result.failed > 0 ? 'info' : 'success', result.message || '智能推荐已刷新')
    } catch (err) {
      const message = err instanceof Error ? err.message : '刷新智能推荐失败'
      onToast('error', message)
    } finally {
      setRecommendBusy('')
    }
  }

  const openDiagnosticLog = async (action: 'view' | 'download') => {
    let popup: Window | null = null
    if (action === 'view') popup = window.open('', '_blank')
    try {
      const link = await api.rawLogLink(action)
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
      onToast('info', `诊断日志链接已生成，${Math.round(link.ttl_seconds / 60)} 分钟内有效`)
    } catch (err) {
      popup?.close()
      onToast('error', err instanceof Error ? err.message : '生成诊断日志链接失败')
    }
  }

  const handleTTS = async () => {
    const did = form.deviceDid || devices.selected_did || devices.devices[0]?.did || ''
    if (!did) {
      setDeviceError('请先保存账号并刷新设备')
      return
    }
    setTtsBusy(true)
    try {
      await api.tts(did, '小爱同学，MiniHomeMusic 已经连接')
      onToast('success', '已发送语音，听听音箱有没有回应')
    } catch (err) {
      const message = err instanceof Error ? err.message : '发送语音失败'
      setDeviceError(message)
      onToast('error', message)
    } finally {
      setTtsBusy(false)
    }
  }

  const logArchiveDirty =
    logArchiveEnabled !== (settings.log_archive_enabled !== false) ||
    logArchiveInterval.trim() !== String(settings.log_archive_interval_days || 7)

  const saveLogArchiveSettings = async () => {
    if (logArchiveSaving) return
    const days = Number(logArchiveInterval)
    if (!Number.isInteger(days) || days < 1 || days > 365) {
      setLogArchiveError('归档周期请输入 1-365 之间的整数天数')
      return
    }
    setLogArchiveSaving(true)
    setLogArchiveError('')
    try {
      const envelope = await api.updateSettings({
        log_archive_enabled: logArchiveEnabled,
        log_archive_interval_days: days,
      })
      onSettingsSaved(envelope)
      onToast(
        'success',
        logArchiveEnabled ? `归档设置已保存：每 ${days} 天自动归档一次` : '归档设置已保存：已关闭定时归档',
      )
    } catch (err) {
      const message = err instanceof Error ? err.message : '保存归档设置失败'
      setLogArchiveError(message)
      onToast('error', message)
    } finally {
      setLogArchiveSaving(false)
    }
  }

  const archiveLogsNow = async () => {
    if (logArchiveBusy) return
    const confirmed = window.confirm(
      '确定将当前全部系统日志归档吗？归档完成后当前日志列表会清空，可在归档日志中检索和下载。',
    )
    if (!confirmed) return
    setLogArchiveBusy(true)
    setLogArchiveError('')
    try {
      const result = await api.archiveAuditLogs()
      onToast('success', `已归档 ${result.archived} 条日志，当前日志列表已清空`)
      await loadLogArchives()
      void onSettingsReload()
    } catch (err) {
      const message = err instanceof Error ? err.message : '归档日志失败'
      setLogArchiveError(message)
      onToast('error', message)
    } finally {
      setLogArchiveBusy(false)
    }
  }

  const settingsCategory = category

  useEffect(() => {
    window.requestAnimationFrame(() => {
      document.querySelector('.main-scroll')?.scrollTo({ top: 0, behavior: 'smooth' })
    })
  }, [settingsCategory, voiceDetailPluginId])

  const selectSettingsCategory = (id: SettingsCategoryId) => {
    onCategoryChange(id)
    window.requestAnimationFrame(() => {
      document.querySelector('.main-scroll')?.scrollTo({ top: 0, behavior: 'smooth' })
    })
  }

  const upgradeRunning = Boolean(upgrade) && upgrade?.phase !== 'done' && upgrade?.phase !== 'error'
  const updatePercent = (() => {
    if (!upgrade) return 0
    if (typeof upgrade.percent === 'number' && Number.isFinite(upgrade.percent)) {
      return Math.max(0, Math.min(100, Math.round(upgrade.percent)))
    }
    if (
      typeof upgrade.downloaded === 'number' &&
      typeof upgrade.total === 'number' &&
      upgrade.total > 0
    ) {
      return Math.max(0, Math.min(100, Math.round((upgrade.downloaded / upgrade.total) * 100)))
    }
    return 0
  })()
  const updateDownloadText =
    upgrade &&
    typeof upgrade.downloaded === 'number' &&
    typeof upgrade.total === 'number' &&
    upgrade.total > 0
      ? `${formatBytes(upgrade.downloaded)} / ${formatBytes(upgrade.total)}`
      : ''
  let updateStatusText = ''
  if (upgrade) {
    switch (upgrade.phase) {
      case 'preparing':
        updateStatusText = upgrade.message || '正在准备升级…'
        break
      case 'checking':
        updateStatusText = upgrade.message || '正在检查更新…'
        break
      case 'downloading':
        updateStatusText = upgrade.message || '正在下载新版本…'
        break
      case 'installing':
        updateStatusText = upgrade.message || '正在安装新版本…'
        break
      case 'restarting':
        updateStatusText = upgrade.message || '正在重启服务…'
        break
      case 'done':
        updateStatusText = upgrade.message || '升级完成，正在重新加载页面…'
        break
      case 'error':
        updateStatusText = upgrade.message || '升级失败，请稍后重试'
        break
    }
  }
  const updateAvailableVersion = updateCheckResult
    ? normalizeVersion(updateCheckResult.latest_version || updateCheckResult.release?.version)
    : ''
  const updateCurrentNotes =
    updateCheckResult?.current_notes || updateCheckResult?.current_release?.notes || ''
  const updateCurrentVersion = updateCheckResult
    ? normalizeVersion(
        updateCheckResult.current_release?.version ||
          updateCheckResult.current_version ||
          system.version,
      )
    : normalizeVersion(system.version)
  const updateLatestVersion = updateCheckResult
    ? normalizeVersion(
        updateCheckResult.latest_version ||
          updateCheckResult.current_version ||
          updateCheckResult.release?.version,
      )
    : ''
  const showUpdateProgressBar =
    upgrade?.phase === 'downloading' &&
    (updatePercent > 0 || Boolean(updateDownloadText))
  const updateDownloadAssets = updateCheckResult
    ? updateCheckResult.asset
      ? [updateCheckResult.asset]
      : updateCheckResult.release?.assets || []
    : []

  if (voiceDetailPlugin) {
    const hasConfigTab = Boolean(
      voiceDetailConfigVariables.length || voiceDetailPlugin.config_actions?.length,
    )
    const activeDetailTab =
      voiceDetailTab === 'config' && !hasConfigTab ? 'basic' : voiceDetailTab
    return (
      <div className="page voice-plugin-detail-page">
        <div className="voice-plugin-page-head">
          <button
            type="button"
            className="btn btn-ghost voice-plugin-back-btn"
            onClick={closeVoicePluginDetail}
            disabled={Boolean(voicePluginBusy)}
          >
            ← 返回语音插件
          </button>
        </div>

        <article className="settings-section voice-plugin-detail-card">
          <div className="voice-plugin-detail-head">
            <div>
              <h2 id="voice-plugin-detail-title">
                {voiceDetailPlugin.name || voiceDetailPlugin.id}
              </h2>
              <p className="voice-plugin-detail-sub">
                {voiceDetailPlugin.version ? `版本 ${voiceDetailPlugin.version}` : '未声明版本'}
                {voiceDetailPlugin.author ? ` · 作者 ${voiceDetailPlugin.author}` : ''}
              </p>
            </div>
            <span
              className={cx(
                'theme-status-pill',
                voiceDetailPlugin.error ? 'is-error' : voiceDetailPlugin.enabled && 'is-on',
              )}
            >
              {voiceDetailPlugin.error
                ? '加载失败'
                : voiceDetailPlugin.enabled
                  ? '已启用'
                  : '已停用'}
            </span>
          </div>

          <div className="voice-plugin-tabs" role="tablist" aria-label="语音插件详情">
            <button
              type="button"
              role="tab"
              aria-selected={activeDetailTab === 'basic'}
              className={cx('voice-plugin-tab', activeDetailTab === 'basic' && 'is-active')}
              onClick={() => setVoiceDetailTab('basic')}
            >
              基本信息
            </button>
            {hasConfigTab ? (
              <button
                type="button"
                role="tab"
                aria-selected={activeDetailTab === 'config'}
                className={cx('voice-plugin-tab', activeDetailTab === 'config' && 'is-active')}
                onClick={() => setVoiceDetailTab('config')}
              >
                插件配置
              </button>
            ) : null}
            <button
              type="button"
              role="tab"
              aria-selected={activeDetailTab === 'commands'}
              className={cx('voice-plugin-tab', activeDetailTab === 'commands' && 'is-active')}
              onClick={() => setVoiceDetailTab('commands')}
            >
              语音指令（{voiceDetailPlugin.commands?.length || 0}）
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeDetailTab === 'help'}
              className={cx('voice-plugin-tab', activeDetailTab === 'help' && 'is-active')}
              onClick={() => setVoiceDetailTab('help')}
            >
              配置帮助
            </button>
          </div>

          {activeDetailTab === 'basic' ? (
            <div className="voice-plugin-tab-panel" role="tabpanel">
              {voiceDetailPlugin.description ? (
                <p className="voice-plugin-detail-desc">{voiceDetailPlugin.description}</p>
              ) : null}
              {voiceDetailPlugin.error ? (
                <p className="field-error" role="alert">
                  {voiceDetailPlugin.error}
                </p>
              ) : null}
              <dl className="voice-plugin-meta-grid">
                <div>
                  <dt>插件标识</dt>
                  <dd>{voiceDetailPlugin.id}</dd>
                </div>
                <div>
                  <dt>插件来源</dt>
                  <dd>
                    {voiceDetailPlugin.builtin
                      ? `内置插件${voiceDetailPlugin.builtin_version ? `（当前内置版本 v${voiceDetailPlugin.builtin_version}）` : ''}`
                      : '用户安装'}
                  </dd>
                </div>
                <div>
                  <dt>插件文件</dt>
                  <dd>{voiceDetailPlugin.file_name || '未命名'}</dd>
                </div>
                {voiceDetailPlugin.update_check_url ? (
                  <div>
                    <dt>版本检查 URL</dt>
                    <dd className="voice-plugin-url">{voiceDetailPlugin.update_check_url}</dd>
                  </div>
                ) : null}
                <div>
                  <dt>最近更新</dt>
                  <dd>{formatDateTime(voiceDetailPlugin.updated_at)}</dd>
                </div>
                <div>
                  <dt>安装时间</dt>
                  <dd>{formatDateTime(voiceDetailPlugin.installed_at)}</dd>
                </div>
              </dl>
              <p className="field-hint voice-plugin-basic-hint">
                需要修改或删除插件，请返回语音插件列表后操作。
              </p>
            </div>
          ) : null}

          {activeDetailTab === 'config' && hasConfigTab ? (
            <div className="voice-plugin-tab-panel" role="tabpanel">
              {voiceConfigSubtabs.length > 0 ? (
                <div
                  className="voice-plugin-subtabs"
                  role="tablist"
                  aria-label="插件配置分区"
                >
                  {voiceConfigSubtabs.map((tab) => (
                    <button
                      key={tab.key}
                      type="button"
                      role="tab"
                      aria-selected={activeConfigSection === tab.key}
                      className={cx(
                        'voice-plugin-subtab',
                        activeConfigSection === tab.key && 'is-active',
                      )}
                      onClick={() => setVoiceConfigSection(tab.key)}
                    >
                      {tab.label}
                    </button>
                  ))}
                </div>
              ) : null}
              {activeVariableGroup ? (
                <section className="voice-plugin-detail-section">
                  <h4>插件配置</h4>
                  <p className="field-hint">
                    保存后，这些设置会在执行对应语音指令时交给插件使用。
                  </p>
                  <div className="voice-plugin-config-group">
                    {activeVariableGroup.name ? <h5>{activeVariableGroup.name}</h5> : null}
                      <div className="form-grid">
                        {activeVariableGroup.variables.map((variable) => (
                          <label className="field" key={variable.key}>
                            <span>{variable.name || variable.key}</span>
                            {variable.type === 'textarea' ? (
                              <textarea
                                rows={3}
                                value={voicePluginVariableValue(voiceDetailPlugin, variable.key)}
                                onChange={(event) =>
                                  handleVoicePluginVariableChange(
                                    voiceDetailPlugin,
                                    variable.key,
                                    event.target.value,
                                  )
                                }
                                placeholder={variable.hint || variable.key}
                                spellCheck={false}
                                disabled={Boolean(voicePluginBusy)}
                              />
                            ) : (
                              <input
                                type={variable.type === 'password' ? 'password' : 'text'}
                                autoComplete="off"
                                value={voicePluginVariableValue(voiceDetailPlugin, variable.key)}
                                onChange={(event) =>
                                  handleVoicePluginVariableChange(
                                    voiceDetailPlugin,
                                    variable.key,
                                    event.target.value,
                                  )
                                }
                                placeholder={variable.hint || variable.key}
                                spellCheck={false}
                                disabled={Boolean(voicePluginBusy)}
                              />
                            )}
                            {variable.hint ? <small>{variable.hint}</small> : null}
                          </label>
                        ))}
                      </div>
                  </div>
                  <div className="voice-plugin-detail-save">
                    <button
                      type="button"
                      className="btn btn-primary"
                      onClick={() => handleSaveVoicePluginVariables(voiceDetailPlugin)}
                      disabled={Boolean(voicePluginBusy)}
                    >
                      {voicePluginBusy === `vars:${voiceDetailPlugin.id}` ? '保存中…' : '保存插件配置'}
                    </button>
                  </div>
                </section>
              ) : null}
              {activeConfigSection === 'devices' ? (
                <section className="voice-plugin-detail-section">
                  <div className="voice-plugin-device-head">
                    <div>
                      <h4>设备与别名</h4>
                      <p className="field-hint">
                        这里列出从 {voiceDetailVendorName} 读取到的设备；直接在设备右侧填写别名并点击“保存别名”，即可用别名进行语音控制。
                      </p>
                    </div>
                    <button
                      type="button"
                      className="btn btn-outline"
                      onClick={() => void loadVoicePluginDevices(voiceDetailPlugin)}
                      disabled={voiceDevicesLoading || Boolean(voicePluginBusy)}
                    >
                      <IconRefresh
                        size={15}
                        className={voiceDevicesLoading ? 'spin' : undefined}
                      />
                      {voiceDevicesLoading ? '加载中…' : '刷新设备列表'}
                    </button>
                  </div>
                  {voiceDevicesError ? (
                    <p className="field-error" role="alert">
                      {voiceDevicesError}
                    </p>
                  ) : null}
                  {voiceDevicesLoading ? (
                    <p className="field-hint">正在加载设备列表…</p>
                  ) : null}
                  {voiceDevices.length > 0 ? (
                    <>
                      <label className="field voice-plugin-device-filter">
                        <span>搜索设备</span>
                        <input
                          type="search"
                          value={voiceDeviceFilter}
                          onChange={(event) => setVoiceDeviceFilter(event.target.value)}
                          placeholder="设备名称、设备标识/地址或别名"
                          spellCheck={false}
                        />
                      </label>
                      <div className="voice-plugin-device-list">
                        {filteredVoiceDevices.length > 0 ? (
                          filteredVoiceDevices.map((device) => (
                            <div className="voice-plugin-device-row" key={device.entity_id}>
                              <div className="voice-plugin-device-info">
                                <strong>{device.name || device.entity_id}</strong>
                                <span>
                                  <code>{device.entity_id}</code>
                                  {device.domain ? ` · ${device.domain}` : ''}
                                  {device.state ? ` · ${device.state}` : ''}
                                  {device.controllable ? ' · 可控' : ''}
                                </span>
                              </div>
                              <label className="field voice-plugin-alias-field">
                                <input
                                  type="text"
                                  value={voiceAliasDrafts[device.entity_id] || ''}
                                  onChange={(event) =>
                                    setVoiceAliasDrafts((prev) => ({
                                      ...prev,
                                      [device.entity_id]: event.target.value,
                                    }))
                                  }
                                  placeholder="别名（可选）"
                                  aria-label={`${device.name || device.entity_id} 的别名`}
                                  spellCheck={false}
                                  disabled={Boolean(voicePluginBusy)}
                                />
                              </label>
                            </div>
                          ))
                        ) : (
                          <p className="field-hint">没有匹配的设备。</p>
                        )}
                      </div>
                      <div className="voice-plugin-detail-save">
                        <button
                          type="button"
                          className="btn btn-primary"
                          onClick={() => handleSaveVoicePluginAliases(voiceDetailPlugin)}
                          disabled={Boolean(voicePluginBusy)}
                        >
                          {voicePluginBusy === `aliases:${voiceDetailPlugin.id}`
                            ? '保存中…'
                            : '保存别名'}
                        </button>
                      </div>
                    </>
                  ) : !voiceDevicesLoading && !voiceDevicesError ? (
                    <p className="field-hint">
                      {isNexhomeVoicePlugin(voiceDetailPlugin)
                        ? '暂无设备。请先填写并保存 NEXHOME 网关地址与 IOTID / SN，然后点击“刷新设备列表”。'
                        : '暂无设备。请先填写并保存 Home Assistant 地址与长期访问令牌，然后点击“刷新设备列表”。'}
                    </p>
                  ) : null}
                </section>
              ) : null}
              {activeConfigSection === 'groups' ? (
                <section className="voice-plugin-detail-section">
                        <h4>设备组（{voiceGroupDrafts.length}）</h4>
                        <p className="field-hint">
                          {voiceGroupDrafts.length > 0
                            ? `已配置 ${voiceGroupDrafts.length} 个设备组。`
                            : '还没有配置设备组。'}
                          把多个设备编成一组后，可以用一句语音指令（例如“打开客厅灯组”）同时控制组内设备。
                        </p>
                        {voiceGroupDrafts.length > 0 ? (
                          <div className="voice-plugin-group-list">
                            {voiceGroupDrafts.map((group) => (
                              <div className="voice-plugin-group-row" key={group.name}>
                                <div className="voice-plugin-group-info">
                                  <strong>{group.name}</strong>
                                  <div className="voice-plugin-group-members">
                                    {group.entity_ids.map((entityId) => {
                                      const device = voiceDevices.find(
                                        (item) => item.entity_id === entityId,
                                      )
                                      return (
                                        <span
                                          className="voice-plugin-group-member"
                                          key={`${group.name}-${entityId}`}
                                        >
                                          {device?.name ? `${device.name} ` : ''}
                                          <code>{entityId}</code>
                                        </span>
                                      )
                                    })}
                                  </div>
                                </div>
                                <button
                                  type="button"
                                  className="btn btn-danger-ghost"
                                  onClick={() => handleRemoveVoiceGroup(group.name)}
                                  disabled={Boolean(voicePluginBusy)}
                                >
                                  删除
                                </button>
                              </div>
                            ))}
                          </div>
                        ) : (
                          <p className="field-hint">还没有设备组。</p>
                        )}
                        <div className="voice-plugin-group-form">
                          <label className="field voice-plugin-group-name-field">
                            <span>设备组名称</span>
                            <input
                              type="text"
                              value={voiceNewGroupName}
                              onChange={(event) => {
                                setVoiceNewGroupName(event.target.value)
                                setVoiceGroupError('')
                              }}
                              placeholder="例如：客厅灯组"
                              spellCheck={false}
                              disabled={Boolean(voicePluginBusy)}
                            />
                          </label>
                          <div className="voice-plugin-group-picker">
                            <span className="voice-plugin-group-picker-label">选择设备</span>
                            {voiceDevices.length === 0 ? (
                              <p className="field-hint">
                                {voiceDevicesLoading
                                  ? '正在加载设备列表，请稍候…'
                                  : voiceDevicesError
                                    ? '设备列表加载失败，请先到「设备与别名」重试刷新。'
                                    : '还没有可用设备，请先到「设备与别名」加载设备列表，再回来选择设备。'}
                              </p>
                            ) : filteredVoiceDevices.length > 0 ? (
                              <div className="voice-plugin-group-checklist">
                                {filteredVoiceDevices.map((device) => (
                                  <label
                                    className="voice-plugin-group-check"
                                    key={device.entity_id}
                                  >
                                    <input
                                      type="checkbox"
                                      checked={Boolean(voiceNewGroupMembers[device.entity_id])}
                                      onChange={(event) =>
                                        setVoiceNewGroupMembers((prev) => ({
                                          ...prev,
                                          [device.entity_id]: event.target.checked,
                                        }))
                                      }
                                      disabled={Boolean(voicePluginBusy)}
                                    />
                                    <span>
                                      <strong>{device.name || device.entity_id}</strong>
                                      <code>{device.entity_id}</code>
                                    </span>
                                  </label>
                                ))}
                              </div>
                            ) : (
                              <p className="field-hint">没有匹配的设备。</p>
                            )}
                          </div>
                          {voiceGroupError ? (
                            <p className="field-error" role="alert">
                              {voiceGroupError}
                            </p>
                          ) : null}
                          <div className="voice-plugin-group-actions">
                            <button
                              type="button"
                              className="btn btn-outline"
                              onClick={handleAddVoiceGroup}
                              disabled={Boolean(voicePluginBusy)}
                            >
                              添加设备组
                            </button>
                            <button
                              type="button"
                              className="btn btn-primary"
                              onClick={() => handleSaveVoicePluginGroups(voiceDetailPlugin)}
                              disabled={Boolean(voicePluginBusy)}
                            >
                              {voicePluginBusy === `groups:${voiceDetailPlugin.id}`
                                ? '保存中…'
                                : '保存设备组'}
                            </button>
                          </div>
                          {voiceGroupSavedNotice ? (
                            <p className="voice-plugin-saved-notice" role="status">
                              {voiceGroupSavedNotice}
                            </p>
                          ) : null}
                        </div>
                </section>
              ) : null}
              {activeConfigSection === 'scenes' ? (
                <section className="voice-plugin-detail-section voice-plugin-scene-section">
                    <h4>情景模式（{voiceSceneDrafts.length}）</h4>
                    <p className="field-hint">
                      {voiceSceneDrafts.length > 0
                        ? `已配置 ${voiceSceneDrafts.length} 个情景模式。`
                        : '还没有配置情景模式。'}
                      一个情景模式包含若干按顺序执行的语音指令。对小爱说“观影模式”或“切换到观影模式”即可触发，并依次执行下面配置的所有步骤。
                    </p>
                    {voiceSceneDrafts.length > 0 ? (
                      <div className="voice-plugin-scene-list">
                        {voiceSceneDrafts.map((scene) => (
                          <div className="voice-plugin-scene-row" key={scene.name}>
                            <div className="voice-plugin-scene-info">
                              <strong>{scene.name}</strong>
                              <ol className="voice-plugin-scene-steps">
                                {scene.steps.map((step, stepIndex) => (
                                  <li
                                    className="voice-plugin-scene-step"
                                    key={`${scene.name}-${stepIndex}`}
                                  >
                                    <span className="voice-plugin-scene-step-index">
                                      {stepIndex + 1}.
                                    </span>
                                    <input
                                      className="voice-plugin-scene-step-input"
                                      type="text"
                                      value={step}
                                      onChange={(event) =>
                                        handleEditVoiceSceneStep(
                                          scene.name,
                                          stepIndex,
                                          event.target.value,
                                        )
                                      }
                                      aria-label={`情景模式「${scene.name}」第 ${stepIndex + 1} 步语音指令`}
                                      spellCheck={false}
                                      disabled={Boolean(voicePluginBusy)}
                                    />
                                    <div className="voice-plugin-scene-step-actions">
                                      <button
                                        type="button"
                                        className="btn btn-ghost voice-plugin-scene-step-btn"
                                        onClick={() =>
                                          handleMoveVoiceSceneStep(scene.name, stepIndex, -1)
                                        }
                                        disabled={Boolean(voicePluginBusy) || stepIndex === 0}
                                        aria-label={`上移第 ${stepIndex + 1} 步`}
                                      >
                                        上移
                                      </button>
                                      <button
                                        type="button"
                                        className="btn btn-ghost voice-plugin-scene-step-btn"
                                        onClick={() =>
                                          handleMoveVoiceSceneStep(scene.name, stepIndex, 1)
                                        }
                                        disabled={
                                          Boolean(voicePluginBusy) ||
                                          stepIndex === scene.steps.length - 1
                                        }
                                        aria-label={`下移第 ${stepIndex + 1} 步`}
                                      >
                                        下移
                                      </button>
                                      <button
                                        type="button"
                                        className="btn btn-danger-ghost voice-plugin-scene-step-btn"
                                        onClick={() =>
                                          handleRemoveVoiceSceneStep(scene.name, stepIndex)
                                        }
                                        disabled={Boolean(voicePluginBusy)}
                                        aria-label={`删除第 ${stepIndex + 1} 步`}
                                      >
                                        删除步骤
                                      </button>
                                    </div>
                                  </li>
                                ))}
                              </ol>
                            </div>
                            <button
                              type="button"
                              className="btn btn-danger-ghost"
                              onClick={() => handleRemoveVoiceScene(scene.name)}
                              disabled={Boolean(voicePluginBusy)}
                            >
                              删除情景
                            </button>
                          </div>
                        ))}
                      </div>
                    ) : (
                      <p className="field-hint">还没有情景模式。</p>
                    )}
                    <div className="voice-plugin-scene-form">
                      <label className="field voice-plugin-scene-name-field">
                        <span>情景模式名称</span>
                        <input
                          type="text"
                          value={voiceNewSceneName}
                          onChange={(event) => {
                            setVoiceNewSceneName(event.target.value)
                            setVoiceSceneError('')
                          }}
                          placeholder="例如：观影模式"
                          spellCheck={false}
                          disabled={Boolean(voicePluginBusy)}
                        />
                      </label>
                      <div className="voice-plugin-scene-step-editor">
                        <label className="field voice-plugin-scene-step-field">
                          <span>语音指令步骤</span>
                          <input
                            type="text"
                            value={voiceNewSceneStepInput}
                            onChange={(event) => {
                              setVoiceNewSceneStepInput(event.target.value)
                              setVoiceSceneError('')
                            }}
                            onKeyDown={(event) => {
                              if (event.key === 'Enter') {
                                event.preventDefault()
                                handleAddVoiceSceneDraftStep()
                              }
                            }}
                            placeholder="例如：关闭客厅的所有窗帘"
                            spellCheck={false}
                            disabled={Boolean(voicePluginBusy)}
                          />
                        </label>
                        <button
                          type="button"
                          className="btn btn-outline"
                          onClick={handleAddVoiceSceneDraftStep}
                          disabled={Boolean(voicePluginBusy)}
                        >
                          添加步骤
                        </button>
                      </div>
                      {voiceNewSceneSteps.length > 0 ? (
                        <ol className="voice-plugin-scene-draft-steps">
                          {voiceNewSceneSteps.map((step, stepIndex) => (
                            <li
                              className="voice-plugin-scene-draft-step"
                              key={stepIndex}
                            >
                              <span className="voice-plugin-scene-step-index">
                                {stepIndex + 1}.
                              </span>
                              <input
                                className="voice-plugin-scene-step-input"
                                type="text"
                                value={step}
                                onChange={(event) =>
                                  handleEditVoiceSceneDraftStep(stepIndex, event.target.value)
                                }
                                aria-label={`新情景模式第 ${stepIndex + 1} 步语音指令`}
                                spellCheck={false}
                                disabled={Boolean(voicePluginBusy)}
                              />
                              <div className="voice-plugin-scene-step-actions">
                                <button
                                  type="button"
                                  className="btn btn-ghost voice-plugin-scene-step-btn"
                                  onClick={() => handleMoveVoiceSceneDraftStep(stepIndex, -1)}
                                  disabled={Boolean(voicePluginBusy) || stepIndex === 0}
                                  aria-label={`上移第 ${stepIndex + 1} 步`}
                                >
                                  上移
                                </button>
                                <button
                                  type="button"
                                  className="btn btn-ghost voice-plugin-scene-step-btn"
                                  onClick={() => handleMoveVoiceSceneDraftStep(stepIndex, 1)}
                                  disabled={
                                    Boolean(voicePluginBusy) ||
                                    stepIndex === voiceNewSceneSteps.length - 1
                                  }
                                  aria-label={`下移第 ${stepIndex + 1} 步`}
                                >
                                  下移
                                </button>
                                <button
                                  type="button"
                                  className="btn btn-danger-ghost voice-plugin-scene-step-btn"
                                  onClick={() => handleRemoveVoiceSceneDraftStep(stepIndex)}
                                  disabled={Boolean(voicePluginBusy)}
                                  aria-label={`移除第 ${stepIndex + 1} 步`}
                                >
                                  移除
                                </button>
                              </div>
                            </li>
                          ))}
                        </ol>
                      ) : (
                        <p className="field-hint">还没有添加步骤，请逐条填写指令并点击“添加步骤”。</p>
                      )}
                      {voiceSceneError ? (
                        <p className="field-error" role="alert">
                          {voiceSceneError}
                        </p>
                      ) : null}
                      <div className="voice-plugin-group-actions voice-plugin-scene-actions">
                        <button
                          type="button"
                          className="btn btn-outline"
                          onClick={handleAddVoiceScene}
                          disabled={Boolean(voicePluginBusy)}
                        >
                          添加情景模式
                        </button>
                        <button
                          type="button"
                          className="btn btn-primary"
                          onClick={() => handleSaveVoicePluginScenes(voiceDetailPlugin)}
                          disabled={Boolean(voicePluginBusy)}
                        >
                          {voicePluginBusy === `scenes:${voiceDetailPlugin.id}`
                            ? '保存中…'
                            : '保存情景模式'}
                        </button>
                      </div>
                      {voiceSceneSavedNotice ? (
                        <p className="voice-plugin-saved-notice" role="status">
                          {voiceSceneSavedNotice}
                        </p>
                      ) : null}
                    </div>
                </section>
              ) : null}
              {activeConfigSection === 'access' && voiceDetailPlugin ? (
                <section className="voice-plugin-detail-section">
                  <div className="voice-plugin-device-head">
                    <div>
                      <h4>设备访问控制</h4>
                      <p className="field-hint">
                        控制哪些设备允许通过语音指令操作。默认不限制（全部设备允许）；白名单与黑名单二选一，只能启用其中一种。
                      </p>
                    </div>
                    <button
                      type="button"
                      className="btn btn-outline"
                      onClick={() => void loadVoicePluginDevices(voiceDetailPlugin)}
                      disabled={voiceDevicesLoading || Boolean(voicePluginBusy)}
                    >
                      <IconRefresh
                        size={15}
                        className={voiceDevicesLoading ? 'spin' : undefined}
                      />
                      {voiceDevicesLoading ? '加载中…' : '刷新列表'}
                    </button>
                  </div>
                  {voiceDevicesError ? (
                    <p className="field-error" role="alert">
                      {voiceDevicesError}
                    </p>
                  ) : null}
                  <div
                    className="voice-plugin-access-modes"
                    role="radiogroup"
                    aria-label="设备访问控制模式"
                  >
                    <label
                      className={cx(
                        'voice-plugin-access-mode',
                        voiceAccessModeDraft === 'all' && 'is-active',
                      )}
                    >
                      <input
                        type="radio"
                        name="voice-access-mode"
                        checked={voiceAccessModeDraft === 'all'}
                        onChange={() => {
                          setVoiceAccessModeDraft('all')
                          setVoiceAccessError('')
                          setVoiceAccessSavedNotice('')
                        }}
                        disabled={Boolean(voicePluginBusy)}
                      />
                      <span>
                        <strong>不限制</strong>
                        <small>默认：全部设备都允许通过语音指令操作</small>
                      </span>
                    </label>
                    <label
                      className={cx(
                        'voice-plugin-access-mode',
                        voiceAccessModeDraft === 'whitelist' && 'is-active',
                      )}
                    >
                      <input
                        type="radio"
                        name="voice-access-mode"
                        checked={voiceAccessModeDraft === 'whitelist'}
                        onChange={() => {
                          setVoiceAccessModeDraft('whitelist')
                          setVoiceAccessError('')
                          setVoiceAccessSavedNotice('')
                        }}
                        disabled={Boolean(voicePluginBusy)}
                      />
                      <span>
                        <strong>白名单</strong>
                        <small>只有选中的设备允许通过语音指令操作</small>
                      </span>
                    </label>
                    <label
                      className={cx(
                        'voice-plugin-access-mode',
                        voiceAccessModeDraft === 'blacklist' && 'is-active',
                      )}
                    >
                      <input
                        type="radio"
                        name="voice-access-mode"
                        checked={voiceAccessModeDraft === 'blacklist'}
                        onChange={() => {
                          setVoiceAccessModeDraft('blacklist')
                          setVoiceAccessError('')
                          setVoiceAccessSavedNotice('')
                        }}
                        disabled={Boolean(voicePluginBusy)}
                      />
                      <span>
                        <strong>黑名单</strong>
                        <small>选中的设备不允许通过语音指令操作，其他设备仍允许</small>
                      </span>
                    </label>
                  </div>
                  {voiceAccessModeDraft !== 'all' ? (
                    <div className="voice-plugin-access-picker">
                      <label className="field voice-plugin-device-filter">
                        <span>搜索设备</span>
                        <input
                          type="search"
                          value={voiceAccessFilter}
                          onChange={(event) => setVoiceAccessFilter(event.target.value)}
                          placeholder="设备名称、设备标识/地址或别名"
                          spellCheck={false}
                        />
                      </label>
                      {voiceDevices.length === 0 ? (
                        <p className="field-hint">
                          {voiceDevicesLoading
                            ? '正在读取设备列表…'
                            : '还没有读取到设备，请点击“刷新列表”加载设备。'}
                        </p>
                      ) : filteredVoiceAccessDevices.length > 0 ? (
                        <div className="voice-plugin-access-list">
                          {filteredVoiceAccessDevices.map((device) => {
                            const alias =
                              voiceAliasDrafts[device.entity_id] ||
                              voiceDetailAliases[device.entity_id] ||
                              ''
                            return (
                              <label className="voice-plugin-access-row" key={device.entity_id}>
                                <input
                                  type="checkbox"
                                  checked={Boolean(voiceAccessSelectedDraft[device.entity_id])}
                                  onChange={(event) =>
                                    setVoiceAccessSelectedDraft((prev) => ({
                                      ...prev,
                                      [device.entity_id]: event.target.checked,
                                    }))
                                  }
                                  disabled={Boolean(voicePluginBusy)}
                                />
                                <span>
                                  <strong>
                                    {device.name || device.entity_id}
                                    {alias ? (
                                      <em className="voice-plugin-access-alias">{alias}</em>
                                    ) : null}
                                  </strong>
                                  <code>
                                    {device.entity_id}
                                    {device.domain ? ` · ${device.domain}` : ''}
                                    {device.controllable ? '' : ' · 不可控'}
                                  </code>
                                </span>
                              </label>
                            )
                          })}
                        </div>
                      ) : (
                        <p className="field-hint">没有匹配的设备。</p>
                      )}
                      <p className="field-hint">
                        {voiceAccessModeDraft === 'whitelist'
                          ? `白名单已选择 ${voiceAccessSelectedCount} 个设备；只有这些设备允许通过语音指令操作。`
                          : `黑名单已选择 ${voiceAccessSelectedCount} 个设备；这些设备不允许通过语音指令操作。`}
                      </p>
                    </div>
                  ) : (
                    <p className="field-hint">
                      当前未限制设备，全部设备都允许通过语音指令操作和查询。
                    </p>
                  )}
                  {voiceAccessError ? (
                    <p className="field-error" role="alert">
                      {voiceAccessError}
                    </p>
                  ) : null}
                  <div className="voice-plugin-detail-save">
                    <button
                      type="button"
                      className="btn btn-primary"
                      onClick={() => handleSaveVoiceAccess(voiceDetailPlugin)}
                      disabled={Boolean(voicePluginBusy)}
                    >
                      {voicePluginBusy === `access:${voiceDetailPlugin.id}`
                        ? '保存中…'
                        : '保存访问控制'}
                    </button>
                  </div>
                  {voiceAccessSavedNotice ? (
                    <p className="voice-plugin-saved-notice" role="status">
                      {voiceAccessSavedNotice}
                    </p>
                  ) : null}
                </section>
              ) : null}
            </div>
          ) : null}

          {activeDetailTab === 'commands' ? (
            <div className="voice-plugin-tab-panel" role="tabpanel">
              <section className="voice-plugin-detail-section">
                <h4>能对它说的语音操作（{voiceDetailPlugin.commands?.length || 0}）</h4>
                {voiceDetailPlugin.commands && voiceDetailPlugin.commands.length > 0 ? (
                  <>
                    <p className="field-hint">
                      下面每项是一类能听懂的操作。先看“作用”，再把“示例口令”里的任意一句说给小爱音箱；同一项里的绿色标签只是不同说法，任选一句即可。
                    </p>
                    <ul className="voice-plugin-commands">
                      {voiceDetailPlugin.commands.map((command, index) => (
                        <li
                          className="voice-plugin-command"
                          key={`${voiceDetailPlugin.id}-${command.id}-${index}`}
                        >
                          <div className="voice-plugin-command-title">
                            <span className="voice-plugin-command-label">作用</span>
                            {command.description ? (
                              <strong>{command.description}</strong>
                            ) : (
                              <code>{command.id}</code>
                            )}
                          </div>
                          {command.examples && command.examples.length > 0 ? (
                            <div className="voice-plugin-examples">
                              <span className="voice-plugin-examples-label">示例口令（任选一句）：</span>
                              {command.examples.map((example, exampleIndex) => (
                                <span
                                  className="voice-plugin-example"
                                  key={`${command.id}-example-${exampleIndex}`}
                                >
                                  {example}
                                </span>
                              ))}
                            </div>
                          ) : null}
                          <details className="voice-plugin-match-details">
                            <summary>高级：指令标识与匹配规则（一般不用看）</summary>
                            <div className="voice-plugin-command-meta">
                              <span>指令标识：</span>
                              <code>{command.id}</code>
                            </div>
                            {command.match ? (
                              <div className="voice-plugin-match-rules">
                                {command.match.split('；').map((rule, ruleIndex) => (
                                  <em key={`${command.id}-rule-${ruleIndex}`}>{rule}</em>
                                ))}
                              </div>
                            ) : null}
                          </details>
                        </li>
                      ))}
                    </ul>
                  </>
                ) : (
                  <p className="field-hint">该插件未声明语音指令。</p>
                )}
              </section>
            </div>
          ) : null}

          {activeDetailTab === 'help' ? (
            <div className="voice-plugin-tab-panel" role="tabpanel">
              <section className="voice-plugin-detail-section">
                <h4>配置帮助</h4>
                {voiceDetailPlugin.help ? (
                  <>
                    {voiceDetailPlugin.help.intro ? (
                      <p className="voice-plugin-help-intro">{voiceDetailPlugin.help.intro}</p>
                    ) : null}
                    {voiceDetailPlugin.help.sections?.map((section, sectionIndex) => (
                      <section
                        className="voice-plugin-help-section"
                        key={`${voiceDetailPlugin.id}-help-${sectionIndex}`}
                      >
                        {section.title ? <h5>{section.title}</h5> : null}
                        {section.items && section.items.length > 0 ? (
                          <ul>
                            {section.items.map((item, itemIndex) => (
                              <li key={`${voiceDetailPlugin.id}-help-${sectionIndex}-${itemIndex}`}>
                                {item}
                              </li>
                            ))}
                          </ul>
                        ) : null}
                      </section>
                    ))}
                  </>
                ) : (
                  <>
                    {voiceDetailPlugin.description ? (
                      <p className="voice-plugin-help-intro">{voiceDetailPlugin.description}</p>
                    ) : null}
                    <p className="field-hint">
                      该插件没有提供详细使用说明，可以先查看“基本信息”“插件配置”和“语音指令”标签页。
                    </p>
                  </>
                )}
              </section>
            </div>
          ) : null}
        </article>
      </div>
    )
  }

  return (
    <div className="page settings-page">
      <div className="settings-toolbar">
        <div className={cx('save-state', dirty && 'is-dirty')}>
          <span className="status-dot" />
          {dirty ? '有未保存的修改' : '所有更改已保存'}
        </div>
        <button type="button" className="btn btn-primary" onClick={() => void save()} disabled={saving || !dirty}>
          {saving ? '保存中…' : '保存更改'}
        </button>
      </div>

      {error ? (
        <div className="banner banner-error" role="alert">
          {error}
        </div>
      ) : null}

      <div className="settings-layout">
        <aside className="settings-nav" aria-label="设置分类">
          <nav>
            {settingsCategories.map((category) => {
              const Icon = category.icon
              return (
                <button
                  key={category.id}
                  type="button"
                  className={cx('settings-nav-item', settingsCategory === category.id && 'is-active')}
                  aria-current={settingsCategory === category.id ? 'page' : undefined}
                  onClick={() => selectSettingsCategory(category.id)}
                >
                  <Icon size={17} />
                  <span>{category.label}</span>
                </button>
              )
            })}
          </nav>
        </aside>
        <div className="settings-content">
          {!auth.lan ? (
            <div className="banner banner-warning lan-notice" role="status">
              <span>
                当前为公网访问：小爱音箱设备发现、扫码登录、语音与音箱播放控制仅支持局域网使用；本地曲库、在线搜歌与浏览器播放仍可正常使用。
              </span>
            </div>
          ) : null}
      <section className="settings-section" hidden={settingsCategory !== 'account'}>
        <div className="section-heading">
          <div>
            <h2>智能音箱</h2>
            <p>登录小米账号后即可发现小爱音箱，并把音乐推送到音箱播放。</p>
          </div>
          <span className={cx('state-pill', devices.devices.length > 0 ? 'is-ok' : 'is-warn')}>
            {devices.devices.length > 0 ? `${devices.devices.length} 台设备` : '未连接设备'}
          </span>
        </div>
        {!auth.lan ? (
          <div className="banner banner-warning lan-notice lan-notice-inline" role="status">
            <span>
              当前为公网访问：小爱音箱设备发现、扫码登录、语音与音箱播放控制仅支持局域网使用；本地曲库、在线搜歌与浏览器播放仍可正常使用。
            </span>
          </div>
        ) : null}
        <div className="form-grid">
          <label className="field">
            <span>小米账号</span>
            <input
              type="text"
              value={form.account}
              onChange={(event) => update('account', event.target.value)}
              placeholder="手机号、邮箱或小米 ID"
              autoComplete="username"
              spellCheck={false}
            />
          </label>
          <label className="field">
            <span>
              密码
              {settings.password_set ? <em className="saved-mark">已保存</em> : null}
            </span>
            <input
              type="password"
              value={form.password}
              onChange={(event) => update('password', event.target.value)}
              placeholder={settings.password_set ? '留空保持不变' : '输入小米账号密码'}
              autoComplete="new-password"
            />
          </label>
        </div>

        <div className="account-qr-row">
          <div className="account-qr-copy">
            <span className="account-qr-icon" aria-hidden="true">
              <IconQrCode size={20} />
            </span>
            <div>
              <strong>使用米家 App 扫码登录</strong>
              <span>推荐优先使用扫码登录，无需输入密码，也能避免新设备安全验证。</span>
            </div>
          </div>
          <button
            type="button"
            className="btn btn-outline"
            onClick={() => setQrLoginOpen(true)}
            disabled={!auth.lan}
            title={!auth.lan ? '扫码登录仅支持局域网使用' : undefined}
          >
            <IconQrCode size={16} />
            扫码登录
          </button>
        </div>

        <details className="advanced-details" open={!settings.password_set && settings.cookie_set}>
          <summary>
            使用浏览器登录信息（可选）
            {settings.cookie_set ? <em className="saved-mark">已保存</em> : null}
          </summary>
          <label className="field">
            <span>浏览器登录信息（Cookie）</span>
            <textarea
              rows={2}
              value={form.cookie}
              onChange={(event) => update('cookie', event.target.value)}
              placeholder={settings.cookie_set ? '留空保持不变' : 'userId=...; passToken=... 或 userId=...; serviceToken=...'}
              spellCheck={false}
            />
            <small>遇到小米安全验证时，可粘贴从浏览器登录小米账号后复制的登录信息；也可以继续使用旧版本保存的登录信息。</small>
          </label>
        </details>

        <div className="device-row">
          <label className="field">
            <span>默认小爱音箱</span>
            <select
              value={form.deviceDid}
              onChange={(event) => update('deviceDid', event.target.value)}
              disabled={devices.devices.length === 0 || !auth.lan}
              title={!auth.lan ? '音箱设备控制仅支持局域网使用' : undefined}
            >
              <option value="">
                {devices.devices.length === 0 ? '暂无设备，先保存并刷新' : '自动选择第一台设备'}
              </option>
              {devices.devices.map((device) => (
                <option key={device.did} value={device.did}>
                  {device.name}（{device.hardware || device.did}）
                </option>
              ))}
            </select>
          </label>
          <div className="device-actions">
            <button
              type="button"
              className="btn btn-outline"
              onClick={handleRefreshClick}
              disabled={saving || refreshing || !auth.lan}
              title={!auth.lan ? '设备发现仅支持局域网使用' : undefined}
            >
              <IconRefresh size={16} className={refreshing ? 'spin' : undefined} />
              {refreshing ? '连接中…' : dirty ? '保存并连接设备' : '刷新设备'}
            </button>
            <button
              type="button"
              className="btn btn-ghost"
              onClick={() => void handleTTS()}
              disabled={ttsBusy || !selectedDevice || !auth.lan}
              title={
                !auth.lan
                  ? '语音测试仅支持局域网使用'
                  : selectedDevice
                    ? '让音箱说一句话测试连接'
                    : '连接设备后可用'
              }
            >
              <IconSpeaker size={16} />
              {ttsBusy ? '发送中…' : '语音测试'}
            </button>
          </div>
        </div>
        {deviceError ? <p className="field-error">{deviceError}</p> : null}
        <label className="toggle-field voice-toggle">
          <input
            type="checkbox"
            checked={form.voiceEnabled}
            onChange={(event) => update('voiceEnabled', event.target.checked)}
          />
          <span>
            <strong>启用语音口令</strong>
            <small>
              开启后，对小爱说“播放本地歌曲 卡农”“播放歌曲 卡农”“播放 卡农”“播放周杰伦的歌”“播放歌单 纯音乐”“下一首”“暂停”“停止播放”等，MiniHomeMusic
              会自动读取你的语音指令，并在小爱音箱上播放本地曲库中的音乐；如果本地找不到对应的歌曲或歌单，会自动在线搜索并下载到音乐目录下的“自动下载”文件夹后再播放。完整指令可在左侧“语音帮助”页面查看，也可在日志中查看匹配情况。
            </small>
          </span>
        </label>
        <p className="field-hint">
          小米账号和密码只保存在这台设备上。频繁登录可能触发小米安全验证，建议连接成功后不要反复刷新设备。
        </p>
      </section>

      <section className="settings-section" hidden={settingsCategory !== 'security'}>
        <div className="section-heading">
          <div>
            <h2>账号与安全</h2>
            <p>
              MiniHomeMusic 有独立的网页登录账号，所有页面和功能都需要登录后才能使用。登录状态会安全保存，退出登录或修改密码后，其他设备上的登录会立即失效。
            </p>
          </div>
          <span className={cx('state-pill', auth.authenticated && 'is-ok')}>
            {auth.authenticated ? '已登录' : '未登录'}
          </span>
        </div>
        <div className="security-intro-card">
          <span className="security-intro-icon" aria-hidden="true">
            <IconShield size={20} />
          </span>
          <div className="security-intro-copy">
            <strong>当前网页访问状态</strong>
            <p>
              {auth.lan
                ? '当前通过局域网访问，可使用小爱音箱的全部功能，包括设备发现、扫码登录、语音控制与音箱播放。'
                : '当前通过公网访问，仅支持本地曲库、在线搜歌、浏览器播放与常规设置；小爱音箱相关控制需在局域网内使用。'}
            </p>
          </div>
        </div>
        <div className="security-meta-grid">
          <div className="security-meta-item">
            <span>当前用户名</span>
            <strong>{auth.username || '未设置'}</strong>
          </div>
          <div className="security-meta-item">
            <span>访问方式</span>
            <strong>{auth.lan ? '局域网访问' : '公网访问'}</strong>
          </div>
          <div className="security-meta-item">
            <span>登录有效至</span>
            <strong>{formatSessionExpiry(auth.expires_at)}</strong>
          </div>
        </div>
        <form className="security-block" onSubmit={submitAccountUpdate} noValidate>
          <div className="security-block-head">
            <div>
              <strong>修改账号与密码</strong>
              <span>修改后当前设备保持登录，其他设备上的登录需要重新确认。</span>
            </div>
          </div>
          <div className="form-grid">
            <label className="field">
              <span>当前密码</span>
              <input
                type="password"
                value={accountForm.currentPassword}
                onChange={(event) => updateAccountField('currentPassword', event.target.value)}
                placeholder="请输入当前登录密码"
                autoComplete="current-password"
                disabled={accountUpdating}
              />
            </label>
            <label className="field">
              <span>新用户名</span>
              <input
                type="text"
                value={accountForm.username}
                onChange={(event) => updateAccountField('username', event.target.value)}
                placeholder="2-32 个字符"
                autoComplete="username"
                spellCheck={false}
                disabled={accountUpdating}
              />
            </label>
            <label className="field">
              <span>新密码</span>
              <input
                type="password"
                value={accountForm.newPassword}
                onChange={(event) => updateAccountField('newPassword', event.target.value)}
                placeholder="留空表示不修改，至少 8 位"
                autoComplete="new-password"
                disabled={accountUpdating}
              />
            </label>
            <label className="field">
              <span>确认新密码</span>
              <input
                type="password"
                value={accountForm.confirmPassword}
                onChange={(event) => updateAccountField('confirmPassword', event.target.value)}
                placeholder="再次输入新密码"
                autoComplete="new-password"
                disabled={accountUpdating}
              />
            </label>
          </div>
          {accountError ? (
            <p className="field-error" role="alert">
              {accountError}
            </p>
          ) : null}
          <div className="security-block-actions">
            <button type="submit" className="btn btn-primary" disabled={accountUpdating}>
              {accountUpdating ? '保存中…' : '更新账号与密码'}
            </button>
            <span className="field-hint">用户名长度 2-32 个字符；新密码至少 8 位，需与确认密码一致；至少修改一项。</span>
          </div>
        </form>
        <div className="security-block">
          <div className="security-block-head">
            <div>
              <strong>已登录设备</strong>
              <span>以下是当前已登录的设备；可以单独让某台设备退出登录，也可以让全部设备退出。</span>
            </div>
            <button
              type="button"
              className="btn btn-ghost"
              onClick={() => void loadSessions()}
              disabled={sessionsLoading}
            >
              <IconRefresh size={15} className={sessionsLoading ? 'spin' : undefined} />
              {sessionsLoading ? '刷新中…' : '刷新'}
            </button>
          </div>
          {sessionsLoading && sessions.length === 0 ? (
            <p className="field-hint">正在读取登录设备…</p>
          ) : sessionsError ? (
            <p className="field-error" role="alert">
              {sessionsError}
            </p>
          ) : sessions.length === 0 ? (
            <p className="field-hint">暂无登录记录。</p>
          ) : (
            <div className="session-list">
              {sessions.map((session) => (
                <div className={cx('session-row', session.current && 'is-current')} key={session.id}>
                  <div className="session-main">
                    <div className="session-title">
                      <strong>{session.ip || '未知地址'}</strong>
                      {session.current ? <span className="session-badge">当前设备</span> : null}
                    </div>
                    <span className="session-agent" title={session.user_agent || undefined}>
                      {truncateUserAgent(session.user_agent)}
                    </span>
                    <span className="session-meta">
                      登录于 {formatDateTime(session.created_at)} · 最近活动 {formatDateTime(session.last_seen_at)} ·
                      到期 {formatDateTime(session.expires_at)}
                    </span>
                  </div>
                  <button
                    type="button"
                    className="btn btn-ghost session-revoke"
                    onClick={() => void handleRevokeSession(session)}
                    disabled={Boolean(sessionBusy)}
                  >
                    {sessionBusy === session.id ? '退出中…' : session.current ? '退出登录' : '退出该设备'}
                  </button>
                </div>
              ))}
            </div>
          )}
          <div className="security-danger-row">
            <div>
              <strong>退出登录</strong>
              <span>退出当前页面登录，或让所有设备上的 MiniHomeMusic 登录同时失效。</span>
            </div>
            <div className="security-danger-actions">
              <button type="button" className="btn btn-outline" onClick={onLogout} disabled={Boolean(sessionBusy)}>
                退出当前登录
              </button>
              {confirmLogoutAll ? (
                <>
                  <button
                    type="button"
                    className="btn btn-danger"
                    onClick={() => void handleLogoutAll()}
                    disabled={Boolean(sessionBusy)}
                  >
                    {sessionBusy === 'all' ? '退出中…' : '确认退出全部设备'}
                  </button>
                  <button
                    type="button"
                    className="btn btn-ghost"
                    onClick={() => setConfirmLogoutAll(false)}
                    disabled={Boolean(sessionBusy)}
                  >
                    取消
                  </button>
                </>
              ) : (
                <button
                  type="button"
                  className="btn btn-danger-ghost"
                  onClick={() => setConfirmLogoutAll(true)}
                  disabled={Boolean(sessionBusy)}
                >
                  退出全部设备
                </button>
              )}
            </div>
          </div>
        </div>
      </section>

      <section className="settings-section" hidden={settingsCategory !== 'playback'}>
        <div className="section-heading">
          <div>
            <h2>播放与访问地址</h2>
            <p>小爱音箱需要能访问这个地址来获取音乐。请填写运行 MiniHomeMusic 的这台设备在家庭局域网中的地址。</p>
          </div>
        </div>
        <label className="field">
          <span>本机地址</span>
          <input
            type="url"
            value={form.hostname}
            onChange={(event) => update('hostname', event.target.value)}
            placeholder="http://192.168.1.10:8090"
            spellCheck={false}
          />
          <small>留空时会自动使用当前网页的地址；如果用 localhost 打开网页，小爱音箱通常访问不到，建议填写这台设备在局域网中的地址。</small>
        </label>
        {system.lan_urls.length > 0 ? (
          <div className="url-suggestions">
            <span>可用的本机地址</span>
            <div>
              {system.lan_urls.slice(0, 4).map((lanURL) => (
                <button
                  key={lanURL}
                  type="button"
                  className={cx('url-chip', form.hostname === lanURL && 'is-active')}
                  onClick={() => update('hostname', lanURL)}
                >
                  {lanURL}
                </button>
              ))}
            </div>
          </div>
        ) : null}
        <div className="form-grid playback-playlist-options">
          <label className="field">
            <span>播放歌单起始歌曲</span>
            <select
              value={form.playlistStartMode}
              onChange={(event) =>
                update('playlistStartMode', event.target.value as SettingsForm['playlistStartMode'])
              }
            >
              <option value="random">从随机一首开始</option>
              <option value="first">从第一首开始</option>
            </select>
            <small>点击“播放全部”或通过语音播放歌单时生效；默认从随机一首开始。</small>
          </label>
          <label className="field">
            <span>播放歌单播放方式</span>
            <select
              value={form.playlistPlayMode}
              onChange={(event) =>
                update('playlistPlayMode', event.target.value as SettingsForm['playlistPlayMode'])
              }
            >
              <option value="shuffle">随机播放</option>
              <option value="repeat_all">顺序循环播放</option>
            </select>
            <small>开始播放歌单时会自动切换到所选播放模式；默认随机播放。</small>
          </label>
        </div>
        <label className="toggle-field">
          <input
            type="checkbox"
            checked={form.fadeEnabled}
            onChange={(event) => update('fadeEnabled', event.target.checked)}
          />
          <span>
            <strong>切歌渐入渐出</strong>
            <small>
              切换歌曲或自动下一首时，先淡出当前音量再淡入新歌。浏览器使用本地音量渐变；小爱音箱通过音量指令分步渐变，因此切歌时会多出约
              1～3 秒的过渡时间（取决于音箱响应速度）。
            </small>
          </span>
        </label>
      </section>

      <section className="settings-section" hidden={settingsCategory !== 'library'}>
        <div className="section-heading">
          <div>
            <h2>本地曲库</h2>
            <p>MiniHomeMusic 会递归扫描音乐目录，一级子文件夹会自动成为歌单。</p>
          </div>
          <span className="state-pill">{library.status.tracks} 首歌曲</span>
        </div>
        <div className="form-grid">
          <div className="field">
            <span>音乐目录</span>
            <div className="path-input-row">
              <input
                type="text"
                value={form.musicPath}
                onChange={(event) => update('musicPath', event.target.value)}
                placeholder="./music 或 /mnt/music"
                spellCheck={false}
              />
              <button
                type="button"
                className="btn btn-outline"
                onClick={() => setDirPickerOpen(true)}
              >
                <IconFolder size={15} />
                选择目录
              </button>
            </div>
            <small>支持 mp3、flac、m4a、wav、ogg、opus、aac 等常见格式；也可以点击“选择目录”浏览并选择文件夹。</small>
          </div>
          <label className="field">
            <span>忽略的文件夹</span>
            <input
              type="text"
              value={form.excludeDirs}
              onChange={(event) => update('excludeDirs', event.target.value)}
              placeholder="tmp, cache, @eaDir"
              spellCheck={false}
            />
            <small>用逗号分隔，扫描时会跳过这些文件夹。</small>
          </label>
        </div>
        {musicPathChanged ? (
          <label className="toggle-field migrate-music-toggle">
            <input
              type="checkbox"
              checked={migrateMusicFiles}
              onChange={(event) => setMigrateMusicFiles(event.target.checked)}
            />
            <span>
              <strong>迁移原音乐目录下的文件</strong>
              <small>
                保存时会把原目录“{settings.music_path || './music'}”中的歌曲和子文件夹移动到新目录；不勾选则只切换音乐目录，原文件保留在原处。
              </small>
            </span>
          </label>
        ) : null}
        <div className="library-status-row">
          <span>
            {library.status.scanning
              ? '正在扫描音乐目录…'
              : library.status.error
                ? `上次扫描失败：${library.status.error}`
                : `最近扫描：${formatDateTime(library.status.last_scan)}`}
          </span>
          <button
            type="button"
            className="btn btn-ghost"
            onClick={onRefreshLibrary}
            disabled={library.status.scanning}
          >
            <IconRefresh size={16} className={library.status.scanning ? 'spin' : undefined} />
            {library.status.scanning ? '扫描中…' : '重新扫描'}
          </button>
        </div>
        <div className="folder-manage-head">
          <div>
            <strong>本地文件夹歌单</strong>
            <span>音乐目录下的一级子文件夹；可改名、删除或新增</span>
          </div>
          <button type="button" className="btn btn-outline" onClick={openCreateFolderDialog}>
            <IconPlus size={15} />
            新增文件夹歌单
          </button>
        </div>
        {aiManagedFolderCount > 0 ? (
          <p className="field-hint">
            另有 {aiManagedFolderCount} 个 AI 推荐主题歌单已从本地文件夹歌单中移出，请在
            <button type="button" className="text-link" onClick={() => selectSettingsCategory('ai')}>
              「AI 推荐」
            </button>
            中管理或刷新。
          </p>
        ) : null}
        {foldersLoading && localLibraryFolders.length === 0 ? (
          <p className="field-hint">正在读取文件夹歌单…</p>
        ) : localLibraryFolders.length === 0 ? (
          <p className="field-hint">
            {aiManagedFolderCount > 0
              ? '没有其它本地文件夹歌单，可点击“新增文件夹歌单”创建。'
              : '还没有本地文件夹歌单，可点击“新增文件夹歌单”创建。'}
          </p>
        ) : (
          <div className="folder-manage-list">
            {localLibraryFolders.map((folder) => (
              <div className="folder-manage-row" key={folder.id}>
                <div className="folder-row-main">
                  <strong>{folder.name}</strong>
                  <span>
                    {folder.track_count} 首歌曲
                    {folder.total_duration > 0 ? ` · 总时长 ${formatTotalDuration(folder.total_duration)}` : ''}
                    {` · 总大小 ${formatBytes(folder.total_size)}`}
                    {` · 创建于 ${formatDateTime(folder.created_at)}`}
                  </span>
                </div>
                <div className="folder-row-actions">
                  <button type="button" className="btn btn-ghost" onClick={() => openRenameFolderDialog(folder)}>
                    改名
                  </button>
                  <button
                    type="button"
                    className="btn btn-ghost folder-delete-btn"
                    onClick={() => openDeleteFolderDialog(folder)}
                  >
                    <IconTrash size={14} />
                    删除
                  </button>
                </div>
              </div>
            ))}
          </div>
        )}
      </section>

      <section className="settings-section" hidden={settingsCategory !== 'plugins'}>
        <div className="section-heading">
          <div>
            <h2>MusicFree 下载插件</h2>
            <p>在这里统一管理下载插件：添加、删除、调整使用顺序、启用或禁用。支持 MusicFree 插件格式，可以从官方列表安装，也可以粘贴插件文件地址或上传本地插件文件。</p>
          </div>
          <span className={cx('state-pill', enabledPluginCount > 0 && 'is-ok')}>
            {plugins.length > 0 ? `${enabledPluginCount}/${plugins.length} 个已启用` : '未安装插件'}
          </span>
        </div>
        <label className="field">
          <span>插件列表来源</span>
          <input
            type="url"
            value={form.pluginListUrl}
            onChange={(event) => update('pluginListUrl', event.target.value)}
            placeholder="https://raw.gitcode.com/maotoumao/MusicFreePlugins/raw/master/plugins.json"
            spellCheck={false}
          />
          <small>修改后点击右上角“保存更改”，再点击下方“刷新插件列表”。默认使用 MusicFree 官方插件列表。</small>
        </label>
        <div className="plugin-install-row">
          <label className="field">
            <span>插件文件地址</span>
            <input
              type="url"
              value={pluginUrl}
              onChange={(event) => setPluginUrl(event.target.value)}
              placeholder="https://gitee.com/kevinr/tvbox/raw/master/musicfree/plugins/xiaowo.js"
              spellCheck={false}
            />
            <small>粘贴 MusicFree 插件文件地址即可安装，安装成功后会自动启用。</small>
          </label>
          <button
            type="button"
            className="btn btn-primary"
            onClick={handleInstallDirect}
            disabled={!pluginUrl.trim() || Boolean(pluginBusy)}
          >
            {pluginBusy === `install:${pluginUrl.trim()}` ? '安装中…' : '安装插件'}
          </button>
        </div>
        <div className="plugin-upload-row">
          <label className={cx('btn btn-outline plugin-upload-btn', Boolean(pluginBusy) && 'is-disabled')}>
            {pluginBusy.startsWith('upload:') ? '上传中…' : '上传插件文件'}
            <input
              type="file"
              accept=".js,.cjs,application/javascript,text/javascript"
              onChange={handleUploadPlugin}
              disabled={Boolean(pluginBusy)}
            />
          </label>
          <span className="field-hint">
            选择本地的 MusicFree 插件文件（.js / .cjs）上传安装；上传同名文件会更新已有插件。
          </span>
        </div>
        <div className="plugin-store-head">
          <span>插件列表</span>
          <button
            type="button"
            className="btn btn-outline"
            onClick={() => void handleLoadStore()}
            disabled={storeLoading}
          >
            <IconRefresh size={16} className={storeLoading ? 'spin' : undefined} />
            {storeLoading ? '加载中…' : '刷新插件列表'}
          </button>
        </div>
        {storeLoaded && storeItems.length > 0 ? (
          <div className="plugin-store-list">
            {storeItems.map((item) => {
              const busy = pluginBusy === `store:${item.url}`
              return (
                <div className="plugin-store-row" key={item.url}>
                  <div className="plugin-row-main">
                    <strong>{item.name}</strong>
                    <span>
                      {item.version ? `v${item.version} · ` : ''}
                      {item.url}
                    </span>
                  </div>
                  <button
                    type="button"
                    className={cx('btn', item.installed ? 'btn-outline' : 'btn-primary')}
                    onClick={() => handleInstallFromStore(item)}
                    disabled={Boolean(pluginBusy)}
                  >
                    {busy ? '处理中…' : item.installed ? '更新' : '安装'}
                  </button>
                </div>
              )
            })}
          </div>
        ) : (
          <p className="field-hint">
            {storeLoaded ? '还没有可安装的插件。' : '点击“刷新插件列表”获取可用插件；也可以直接粘贴插件地址安装。'}
          </p>
        )}
        {plugins.length > 0 ? (
          <>
            <p className="field-hint plugin-order-hint">
              优先级按从上到下排列：越靠前越优先参与搜索和自动下载；使用 ↑ / ↓ 调整顺序。
            </p>
            <div className="plugin-installed-list">
              {plugins.map((plugin, index) => {
                const busy = pluginBusy.includes(plugin.id)
                const supportsPlayback = plugin.methods?.includes('getMediaSource')
                return (
                  <div className={cx('plugin-card', !plugin.enabled && 'is-disabled')} key={plugin.id}>
                    <div className="plugin-card-head">
                      <div className="plugin-row-main">
                        <strong>
                          <span className="plugin-index">#{index + 1}</span>
                          {plugin.name}
                          {plugin.version ? <em>v{plugin.version}</em> : null}
                        </strong>
                      <span>
                        {plugin.platform}
                        {plugin.author ? ` · ${plugin.author}` : ''}
                        {supportsPlayback ? ' · 支持播放/下载' : ' · 仅搜索'}
                        {plugin.description ? ` · ${plugin.description}` : ''}
                      </span>
                      <span title={plugin.url || plugin.upload_name || ''}>
                        {plugin.url || (plugin.upload_name ? `上传文件：${plugin.upload_name}` : '本地上传文件')}
                      </span>
                    </div>
                    <div className="plugin-actions">
                      <div className="plugin-order-buttons" aria-label="调整插件优先顺序">
                        <button
                          type="button"
                          className="btn btn-ghost plugin-order-btn"
                          title="提高优先级"
                          aria-label="提高优先级"
                          onClick={() => handleMovePlugin(plugin, -1)}
                          disabled={Boolean(pluginBusy) || index === 0}
                        >
                          ↑
                        </button>
                        <button
                          type="button"
                          className="btn btn-ghost plugin-order-btn"
                          title="降低优先级"
                          aria-label="降低优先级"
                          onClick={() => handleMovePlugin(plugin, 1)}
                          disabled={Boolean(pluginBusy) || index === plugins.length - 1}
                        >
                          ↓
                        </button>
                      </div>
                      <label className="plugin-toggle">
                        <input
                          type="checkbox"
                          checked={plugin.enabled}
                          onChange={(event) => handleTogglePlugin(plugin, event.target.checked)}
                          disabled={Boolean(pluginBusy)}
                        />
                        启用
                      </label>
                      {plugin.url ? (
                        <button
                          type="button"
                          className="btn btn-ghost"
                          onClick={() => handleUpdatePlugin(plugin)}
                          disabled={Boolean(pluginBusy)}
                        >
                          {pluginBusy === `update:${plugin.id}` ? '更新中…' : '更新'}
                        </button>
                      ) : null}
                      <button
                        type="button"
                        className="btn btn-ghost"
                        onClick={() => handleRemovePlugin(plugin)}
                        disabled={Boolean(pluginBusy)}
                      >
                        {pluginBusy === `remove:${plugin.id}` ? '移除中…' : '移除'}
                      </button>
                    </div>
                  </div>
                  {plugin.error ? <p className="field-error">{plugin.error}</p> : null}
                  {plugin.variables && plugin.variables.length > 0 ? (
                    <div className="plugin-variables">
                      <div className="form-grid">
                        {plugin.variables.map((variable) => (
                          <label className="field" key={variable.key}>
                            <span>{variable.name || variable.key}</span>
                            <input
                              type={variable.type === 'password' ? 'password' : 'text'}
                              value={pluginVariableValue(plugin, variable.key)}
                              onChange={(event) =>
                                handlePluginVariableChange(plugin, variable.key, event.target.value)
                              }
                              placeholder={variable.hint || variable.key}
                              spellCheck={false}
                            />
                          </label>
                        ))}
                      </div>
                      <button
                        type="button"
                        className="btn btn-outline"
                        onClick={() => handleSavePluginVariables(plugin)}
                        disabled={Boolean(pluginBusy)}
                      >
                        {pluginBusy === `vars:${plugin.id}` ? '保存中…' : '保存插件配置'}
                      </button>
                    </div>
                  ) : null}
                  </div>
                )
              })}
            </div>
          </>
        ) : null}
        {pluginError ? <p className="field-error">{pluginError}</p> : null}
      </section>

      <section className="settings-section" hidden={settingsCategory !== 'voice'}>
        <div className="section-heading">
          <div>
            <h2>语音插件</h2>
            <p>
              用语音插件扩展能听懂的口令：启用后，小爱识别到匹配的口令时会依次交给插件执行；内置语音口令和 AI 推荐主题的语音命令会优先处理。请只安装来源可信的插件。
            </p>
          </div>
          <span className={cx('state-pill', enabledVoicePluginCount > 0 && 'is-ok')}>
            {voicePlugins.length > 0
              ? `${enabledVoicePluginCount}/${voicePlugins.length} 个已启用`
              : '未安装插件'}
          </span>
        </div>
        <label className="toggle-field voice-plugin-autoupgrade-toggle">
          <input
            type="checkbox"
            checked={form.voicePluginAutoUpgrade}
            onChange={(event) => update('voicePluginAutoUpgrade', event.target.checked)}
          />
          <span>
            <strong>自动升级内置语音插件</strong>
            <small>
              开启后，启动时或重新开启该选项时，如果内置语音插件（Home Assistant、NEXHOME、米家）有更新版本会自动升级，并保留已启用状态和插件配置；关闭后，检测到新版本时会在插件列表显示“升级”按钮，可手动升级。修改后请点击右上角“保存更改”。
            </small>
          </span>
        </label>
        <div
          className="voice-plugin-tabs voice-settings-tabs"
          role="tablist"
          aria-label="语音插件设置分组"
        >
          <button
            type="button"
            className={cx('voice-plugin-tab', voiceMainTab === 'plugins' && 'is-active')}
            onClick={() => setVoiceMainTab('plugins')}
            role="tab"
            aria-selected={voiceMainTab === 'plugins'}
          >
            插件管理（{voicePlugins.length}）
          </button>
          <button
            type="button"
            className={cx('voice-plugin-tab', voiceMainTab === 'shared' && 'is-active')}
            onClick={() => setVoiceMainTab('shared')}
            role="tab"
            aria-selected={voiceMainTab === 'shared'}
          >
            跨插件配置（{voiceSharedGroups.length + voiceSharedScenes.length}）
          </button>
          <button
            type="button"
            className={cx('voice-plugin-tab', voiceMainTab === 'test' && 'is-active')}
            onClick={() => setVoiceMainTab('test')}
            role="tab"
            aria-selected={voiceMainTab === 'test'}
          >
            测试语音指令
          </button>
        </div>
        {voiceMainTab === 'plugins' ? (
          <>
        <div className="plugin-store-head">
          <span>已安装语音插件</span>
          <div className="voice-plugin-toolbar">
            <button type="button" className="btn btn-primary" onClick={openCreateVoicePlugin}>
              <IconPlus size={15} />
              新增语音插件
            </button>
            <label className={cx('btn btn-outline plugin-upload-btn', Boolean(voicePluginBusy) && 'is-disabled')}>
              {voicePluginBusy.startsWith('upload:') ? '上传中…' : '上传插件文件'}
              <input
                type="file"
                accept=".js,.cjs,application/javascript,text/javascript"
                onChange={handleUploadVoicePlugin}
                disabled={Boolean(voicePluginBusy)}
              />
            </label>
            <button
              type="button"
              className="btn btn-outline"
              onClick={() => void loadVoicePlugins(true)}
              disabled={voicePluginsLoading}
            >
              <IconRefresh size={16} className={voicePluginsLoading ? 'spin' : undefined} />
              {voicePluginsLoading ? '刷新中…' : '刷新'}
            </button>
          </div>
        </div>
        {voiceMissingBuiltins.length > 0 ? (
          <div className="voice-plugin-missing-panel">
            <div className="voice-plugin-device-head">
              <div>
                <h4>可恢复的内置语音插件</h4>
                <p className="field-hint">
                  以下内置语音插件已被删除，恢复后会按默认状态重新安装（默认停用），并保留原有内置顺序；不会影响其他语音插件的配置。
                </p>
              </div>
              <button
                type="button"
                className="btn btn-outline"
                onClick={() => handleRestoreVoiceBuiltin()}
                disabled={Boolean(voicePluginBusy)}
              >
                {voicePluginBusy === 'restore:all' ? '恢复中…' : '恢复全部内置插件'}
              </button>
            </div>
            <div className="plugin-installed-list voice-plugin-missing-list">
              {voiceMissingBuiltins.map((plugin) => (
                <div className="plugin-card voice-plugin-card" key={plugin.id}>
                  <div className="plugin-card-head">
                    <div className="plugin-row-main">
                      <strong>
                        {plugin.name || plugin.id}
                        {plugin.version ? <em>v{plugin.version}</em> : null}
                        <span className="theme-status-pill is-builtin">内置 · 已删除</span>
                      </strong>
                      <span
                        className="voice-plugin-summary"
                        title={plugin.description || undefined}
                      >
                        {plugin.description || plugin.file_name || plugin.id}
                      </span>
                    </div>
                    <div className="plugin-actions">
                      <button
                        type="button"
                        className="btn btn-primary"
                        onClick={() => handleRestoreVoiceBuiltin(plugin.id)}
                        disabled={Boolean(voicePluginBusy)}
                      >
                        {voicePluginBusy === `restore:${plugin.id}` ? '恢复中…' : '恢复'}
                      </button>
                    </div>
                  </div>
                </div>
              ))}
            </div>
          </div>
        ) : null}
        {voicePluginsLoading && voicePlugins.length === 0 ? (
          <p className="field-hint">正在读取语音插件…</p>
        ) : voicePlugins.length === 0 ? (
          <p className="field-hint">
            还没有语音插件，点击“新增语音插件”创建，也可以上传本地的 .js / .cjs 插件文件。
          </p>
        ) : (
          <div className="plugin-installed-list">
            {voicePlugins.map((plugin) => {
              const commandCount = plugin.commands?.length || 0
              const hasConfig = Boolean(plugin.variables && plugin.variables.length > 0)
              const summary = plugin.description || (commandCount > 0 ? `${commandCount} 条语音指令` : '暂无描述')
              const checkResult = voiceUpdateChecks[plugin.id]
              const updateAvailable = plugin.builtin
                ? Boolean(plugin.update_available)
                : Boolean(checkResult?.update_available)
              const latestVersion = plugin.builtin
                ? plugin.latest_version
                : checkResult?.latest_version
              const checkingUpdate = Boolean(voiceCheckBusy[plugin.id])
              const canCheckUpdate = !plugin.builtin && Boolean(plugin.update_check_url?.trim())
              return (
                <div
                  className={cx('plugin-card voice-plugin-card', !plugin.enabled && 'is-disabled')}
                  key={plugin.id}
                >
                  <div className="plugin-card-head">
                    <div className="plugin-row-main">
                      <strong>
                        {plugin.name || plugin.id}
                        {plugin.version ? <em>v{plugin.version}</em> : null}
                        {plugin.builtin ? (
                          <span className="theme-status-pill is-builtin">内置</span>
                        ) : null}
                        <span
                          className={cx(
                            'theme-status-pill',
                            plugin.error ? 'is-error' : plugin.enabled && 'is-on',
                          )}
                        >
                          {plugin.error ? '加载失败' : plugin.enabled ? '已启用' : '已停用'}
                        </span>
                        {updateAvailable ? (
                          <span className="theme-status-pill is-update">
                            有新版本{latestVersion ? ` v${latestVersion}` : ''}
                          </span>
                        ) : null}
                      </strong>
                      <span className="voice-plugin-summary" title={plugin.description || undefined}>
                        {summary}
                        {plugin.description && commandCount > 0 ? ` · ${commandCount} 条指令` : ''}
                      </span>
                    </div>
                    <div className="plugin-actions">
                      <label className="plugin-toggle">
                        <input
                          type="checkbox"
                          checked={plugin.enabled}
                          onChange={(event) => handleToggleVoicePlugin(plugin, event.target.checked)}
                          disabled={Boolean(voicePluginBusy)}
                        />
                        启用
                      </label>
                      {updateAvailable ? (
                        <button
                          type="button"
                          className="btn btn-primary"
                          onClick={() => handleUpgradeVoicePlugin(plugin)}
                          disabled={Boolean(voicePluginBusy)}
                          title={
                            latestVersion
                              ? `升级到 v${latestVersion}，保留当前启用状态和插件配置`
                              : '升级到最新版本，保留当前启用状态和插件配置'
                          }
                        >
                          {voicePluginBusy === `upgrade:${plugin.id}` ? '升级中…' : '升级'}
                        </button>
                      ) : null}
                      {canCheckUpdate ? (
                        <button
                          type="button"
                          className="btn btn-ghost"
                          onClick={() => void handleCheckVoicePluginUpdate(plugin)}
                          disabled={Boolean(voicePluginBusy) || checkingUpdate}
                          title={plugin.update_check_url}
                        >
                          {checkingUpdate ? '检查中…' : '检查更新'}
                        </button>
                      ) : null}
                      <button
                        type="button"
                        className="btn btn-outline"
                        onClick={() => openVoicePluginDetail(plugin)}
                        disabled={Boolean(voicePluginBusy)}
                      >
                        {hasConfig ? '详情 / 配置' : '详情'}
                      </button>
                      <button
                        type="button"
                        className="btn btn-ghost"
                        onClick={() => openEditVoicePlugin(plugin)}
                        disabled={Boolean(voicePluginBusy)}
                      >
                        编辑
                      </button>
                      <button
                        type="button"
                        className="btn btn-ghost voice-plugin-remove"
                        onClick={() => handleRemoveVoicePlugin(plugin)}
                        disabled={Boolean(voicePluginBusy)}
                      >
                        {voicePluginBusy === `remove:${plugin.id}` ? '删除中…' : '删除'}
                      </button>
                    </div>
                  </div>
                </div>
              )
            })}
          </div>
        )}
        {voicePluginError ? <p className="field-error">{voicePluginError}</p> : null}
          </>
        ) : null}
        {voiceMainTab === 'shared' ? (
          <div className="voice-plugin-tab-panel">
        <div className="voice-shared-panel">
          <div className="voice-plugin-device-head">
            <div>
              <h4>跨插件设备组与情景模式</h4>
              <p className="field-hint">
                把不同语音插件（例如 Home Assistant、NEXHOME、米家）里的设备编成同一个设备组，或把多个插件的语音指令编成同一个情景模式。共享配置优先于单个插件内的同名配置，保存后可直接在下方测试。
              </p>
            </div>
          </div>
          {voiceSharedError ? (
            <p className="field-error" role="alert">
              {voiceSharedError}
            </p>
          ) : null}
          {voiceSharedDevicesError ? (
            <p className="field-error" role="alert">
              {voiceSharedDevicesError}
            </p>
          ) : null}
          <div
            className="voice-plugin-subtabs voice-shared-subtabs"
            role="tablist"
            aria-label="跨插件配置分组"
          >
            <button
              type="button"
              className={cx('voice-plugin-subtab', voiceSharedSubtab === 'scenes' && 'is-active')}
              onClick={() => setVoiceSharedSubtab('scenes')}
              role="tab"
              aria-selected={voiceSharedSubtab === 'scenes'}
            >
              情景模式（{voiceSharedScenes.length}）
            </button>
            <button
              type="button"
              className={cx('voice-plugin-subtab', voiceSharedSubtab === 'groups' && 'is-active')}
              onClick={() => setVoiceSharedSubtab('groups')}
              role="tab"
              aria-selected={voiceSharedSubtab === 'groups'}
            >
              设备组（{voiceSharedGroups.length}）
            </button>
          </div>

          {voiceSharedSubtab === 'groups' ? (
          <section className="voice-plugin-group-section">
            <h4>跨插件设备组（{voiceSharedGroups.length}）</h4>
            <p className="field-hint">
              {voiceSharedGroups.length > 0
                ? `已配置 ${voiceSharedGroups.length} 个跨插件设备组。`
                : '还没有跨插件设备组。'}
              组内设备可以来自不同插件；说出“打开客厅灯组”“把客厅灯组亮度调到 50%”“查询客厅灯组状态”等口令时，会把组名替换成各设备的语音名称并交给对应插件执行。
            </p>
            {voiceSharedGroups.length > 0 ? (
              <div className="voice-plugin-group-list">
                {voiceSharedGroups.map((group) => (
                  <div className="voice-plugin-group-row" key={group.name}>
                    <div className="voice-plugin-group-info">
                      <strong>{group.name}</strong>
                      <div className="voice-plugin-group-members">
                        {group.devices.map((device) => {
                          const pluginName =
                            voicePlugins.find((plugin) => plugin.id === device.plugin_id)?.name ||
                            device.plugin_name ||
                            device.plugin_id
                          return (
                            <span
                              className="voice-plugin-group-member"
                              key={`${group.name}-${sharedDeviceKey(device.plugin_id, device.entity_id)}`}
                            >
                              <em className="voice-shared-plugin-tag">{pluginName}</em>
                              {device.name || device.target || device.entity_id}
                              <code>{device.entity_id}</code>
                            </span>
                          )
                        })}
                      </div>
                    </div>
                    <button
                      type="button"
                      className="btn btn-danger-ghost"
                      onClick={() => handleRemoveVoiceSharedGroup(group.name)}
                      disabled={Boolean(voiceSharedBusy)}
                    >
                      删除
                    </button>
                  </div>
                ))}
              </div>
            ) : (
              <p className="field-hint">还没有跨插件设备组。</p>
            )}
            <div className="voice-plugin-group-form">
              <label className="field voice-plugin-group-name-field">
                <span>设备组名称</span>
                <input
                  type="text"
                  value={voiceSharedNewGroupName}
                  onChange={(event) => {
                    setVoiceSharedNewGroupName(event.target.value)
                    setVoiceSharedGroupError('')
                  }}
                  placeholder="例如：全屋灯组"
                  spellCheck={false}
                  disabled={Boolean(voiceSharedBusy)}
                />
              </label>
              <div className="voice-plugin-group-picker">
                <span className="voice-plugin-group-picker-label">
                  选择设备（仅显示已启用语音插件的设备，可跨插件多选，使用各插件当前别名或设备名称作为语音名称）
                </span>
                <div className="voice-plugin-group-picker-toolbar">
                  <label className="field voice-plugin-device-filter">
                    <span>搜索设备</span>
                    <input
                      type="search"
                      value={voiceSharedDeviceFilter}
                      onChange={(event) => setVoiceSharedDeviceFilter(event.target.value)}
                      placeholder="设备名称、标识/地址、插件或语音名称"
                      spellCheck={false}
                    />
                  </label>
                  <button
                    type="button"
                    className="btn btn-outline"
                    onClick={() => void loadVoiceSharedDevices(true)}
                    disabled={
                      voiceSharedDevicesLoading || voicePluginsLoading || Boolean(voiceSharedBusy)
                    }
                  >
                    <IconRefresh
                      size={15}
                      className={voiceSharedDevicesLoading ? 'spin' : undefined}
                    />
                    {voiceSharedDevicesLoading ? '读取中…' : '刷新列表'}
                  </button>
                </div>
                {enabledVoiceSharedDevices.length === 0 ? (
                  <p className="field-hint">
                    {voiceSharedDevicesLoading
                      ? '正在读取已启用语音插件的设备列表…'
                      : voiceSharedDevicesLoaded
                        ? '已启用的语音插件暂未返回设备，请先启用插件并到对应插件的“设备与别名”配置和刷新设备列表。'
                        : '点击“刷新列表”，读取已启用语音插件当前的设备。'}
                  </p>
                ) : filteredVoiceSharedDevices.length > 0 ? (
                  <div className="voice-plugin-group-checklist">
                    {filteredVoiceSharedDevices.map((device) => (
                      <label className="voice-plugin-group-check" key={device.key}>
                        <input
                          type="checkbox"
                          checked={Boolean(voiceSharedNewGroupMembers[device.key])}
                          onChange={(event) =>
                            setVoiceSharedNewGroupMembers((prev) => ({
                              ...prev,
                              [device.key]: event.target.checked,
                            }))
                          }
                          disabled={Boolean(voiceSharedBusy)}
                        />
                        <span>
                          <strong>
                            {device.name || device.entity_id}
                            <em className="voice-shared-plugin-tag">{device.plugin_name}</em>
                          </strong>
                          <code>
                            {device.entity_id}
                            {device.domain ? ` · ${device.domain}` : ''}
                            {device.state ? ` · ${device.state}` : ''}
                            {device.controllable ? ' · 可控' : ''}
                          </code>
                          {device.target && device.target !== device.name ? (
                            <span className="voice-shared-device-target">
                              语音名称：{device.target}
                            </span>
                          ) : null}
                        </span>
                      </label>
                    ))}
                  </div>
                ) : (
                  <p className="field-hint">没有匹配的设备。</p>
                )}
              </div>
              {voiceSharedGroupError ? (
                <p className="field-error" role="alert">
                  {voiceSharedGroupError}
                </p>
              ) : null}
              <div className="voice-plugin-group-actions">
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={handleAddVoiceSharedGroup}
                  disabled={Boolean(voiceSharedBusy)}
                >
                  添加设备组
                </button>
                <button
                  type="button"
                  className="btn btn-primary"
                  onClick={handleSaveVoiceSharedGroups}
                  disabled={Boolean(voiceSharedBusy)}
                >
                  {voiceSharedBusy === 'groups' ? '保存中…' : '保存设备组'}
                </button>
              </div>
              {voiceSharedGroupSavedNotice ? (
                <p className="voice-plugin-saved-notice" role="status">
                  {voiceSharedGroupSavedNotice}
                </p>
              ) : null}
            </div>
          </section>
          ) : null}

          {voiceSharedSubtab === 'scenes' ? (
          <section className="voice-plugin-group-section voice-plugin-scene-section">
            <div className="voice-plugin-device-head">
              <div>
                <h4>跨插件情景模式（{voiceSharedScenes.length}）</h4>
                <p className="field-hint">
                  {voiceSharedScenes.length > 0
                    ? `已配置 ${voiceSharedScenes.length} 个跨插件情景模式。`
                    : '还没有跨插件情景模式。'}
                  每一步都是一条语音指令，可以分别交给不同插件执行，也可以引用上面的跨插件设备组；可为一个情景模式添加多个别名（说名称或任分别名都能触发）；每个步骤还可设置时间段前置条件，不满足条件时跳过该步骤；也可以配置退出情景模式时执行的动作（可选，默认不执行）。对小爱说“观影模式”或“切换到观影模式”即可依次执行，说“退出观影模式”可触发退出动作。
                </p>
              </div>
              <div className="voice-plugin-toolbar">
                <button
                  type="button"
                  className="btn btn-primary"
                  onClick={openCreateVoiceSharedSceneDialog}
                  disabled={Boolean(voiceSharedBusy)}
                >
                  添加情景模式
                </button>
              </div>
            </div>
            {voiceSharedSceneError ? (
              <p className="field-error" role="alert">
                {voiceSharedSceneError}
              </p>
            ) : null}
            {voiceSharedScenes.length > 0 ? (
              <div className="voice-plugin-scene-list">
                {voiceSharedScenes.map((scene) => {
                  const expanded = Boolean(voiceSharedSceneExpanded[scene.name])
                  const testing = voiceSharedSceneTesting === scene.name
                  const testResult =
                    voiceSharedSceneTestResult?.scene === scene.name
                      ? voiceSharedSceneTestResult
                      : null
                  return (
                    <div className="voice-plugin-scene-row" key={scene.name}>
                      <div className="voice-plugin-scene-info">
                        <button
                          type="button"
                          className="voice-plugin-scene-toggle"
                          onClick={() => toggleVoiceSharedSceneExpanded(scene.name)}
                          aria-expanded={expanded}
                          aria-label={`${expanded ? '收起' : '展开'}跨插件情景模式「${scene.name}」的步骤`}
                        >
                          <span className="voice-plugin-scene-caret" aria-hidden="true">
                            {expanded ? '▾' : '▸'}
                          </span>
                          <strong>{scene.name}</strong>
                          <span className="voice-plugin-scene-step-count">
                            {scene.steps.length} 步
                          </span>
                          {scene.aliases && scene.aliases.length > 0 ? (
                            <span className="voice-plugin-scene-step-count">
                              · {scene.aliases.length} 个别名
                            </span>
                          ) : null}
                          {scene.exit_steps && scene.exit_steps.length > 0 ? (
                            <span className="voice-plugin-scene-step-count">
                              · 退出 {scene.exit_steps.length} 项
                            </span>
                          ) : null}
                        </button>
                        {expanded ? (
                          <>
                            {scene.aliases && scene.aliases.length > 0 ? (
                              <div className="voice-plugin-scene-aliases-preview">
                                <span className="voice-plugin-scene-exit-preview-label">
                                  别名：
                                </span>
                                <span className="voice-plugin-scene-aliases-chips">
                                  {scene.aliases.map((alias) => (
                                    <span
                                      className="voice-plugin-scene-alias-chip"
                                      key={`${scene.name}-alias-${alias}`}
                                    >
                                      {alias}
                                    </span>
                                  ))}
                                </span>
                              </div>
                            ) : null}
                            <ol className="voice-plugin-scene-steps">
                              {scene.steps.map((step, stepIndex) => (
                                <li
                                  className="voice-plugin-scene-step"
                                  key={`${scene.name}-${stepIndex}`}
                                >
                                  <span className="voice-plugin-scene-step-index">
                                    {stepIndex + 1}.
                                  </span>
                                  <span className="voice-plugin-scene-step-text">
                                    {step.command}
                                  </span>
                                  {step.condition?.type === 'time_range' &&
                                  step.condition.start &&
                                  step.condition.end ? (
                                    <span className="voice-plugin-scene-step-condition">
                                      仅 {step.condition.start}–{step.condition.end}
                                    </span>
                                  ) : null}
                                </li>
                              ))}
                            </ol>
                            {scene.exit_steps && scene.exit_steps.length > 0 ? (
                              <div className="voice-plugin-scene-exit-preview">
                                <span className="voice-plugin-scene-exit-preview-label">
                                  退出时执行：
                                </span>
                                <ol className="voice-plugin-scene-steps">
                                  {scene.exit_steps.map((step, stepIndex) => (
                                    <li
                                      className="voice-plugin-scene-step"
                                      key={`${scene.name}-exit-${stepIndex}`}
                                    >
                                      <span className="voice-plugin-scene-step-index">
                                        {stepIndex + 1}.
                                      </span>
                                      <span className="voice-plugin-scene-step-text">
                                        {step.command}
                                      </span>
                                      {step.condition?.type === 'time_range' &&
                                      step.condition.start &&
                                      step.condition.end ? (
                                        <span className="voice-plugin-scene-step-condition">
                                          仅 {step.condition.start}–{step.condition.end}
                                        </span>
                                      ) : null}
                                    </li>
                                  ))}
                                </ol>
                              </div>
                            ) : null}
                          </>
                        ) : null}
                        {testResult ? (
                          <p
                            className={cx(
                              'voice-plugin-test-result',
                              'voice-plugin-scene-test-result',
                              testResult.kind === 'success'
                                ? 'is-ok'
                                : testResult.kind === 'error'
                                  ? 'is-error'
                                  : 'is-info',
                            )}
                            role="status"
                          >
                            {testResult.text}
                          </p>
                        ) : null}
                      </div>
                      <div className="voice-plugin-scene-actions">
                        <button
                          type="button"
                          className="btn btn-outline"
                          onClick={() => void handleTestVoiceSharedScene(scene)}
                          disabled={
                            Boolean(voiceSharedSceneTesting) ||
                            Boolean(voiceSharedBusy) ||
                            voicePluginsLoading
                          }
                        >
                          {testing ? '测试中…' : '触发测试'}
                        </button>
                        <button
                          type="button"
                          className="btn btn-outline"
                          onClick={() => openEditVoiceSharedSceneDialog(scene)}
                          disabled={Boolean(voiceSharedBusy)}
                        >
                          编辑
                        </button>
                        <button
                          type="button"
                          className="btn btn-danger-ghost"
                          onClick={() => handleRequestRemoveVoiceSharedScene(scene.name)}
                          disabled={Boolean(voiceSharedBusy)}
                        >
                          删除
                        </button>
                      </div>
                    </div>
                  )
                })}
              </div>
            ) : (
              <p className="field-hint">还没有跨插件情景模式，点击“添加情景模式”创建。</p>
            )}
            {voiceSharedSceneSavedNotice ? (
              <p className="voice-plugin-saved-notice" role="status">
                {voiceSharedSceneSavedNotice}
              </p>
            ) : null}
          </section>
          ) : null}
        </div>
          </div>
        ) : null}
        {voiceMainTab === 'test' ? (
          <div className="voice-plugin-tab-panel">
        <div className="voice-plugin-tester">
          <div className="voice-plugin-tester-head">
            <strong>测试语音指令</strong>
            <span>输入模拟口令，查看匹配到的语音插件及返回结果；不会控制音箱播放。</span>
          </div>
          <form
            className="voice-plugin-test-row"
            onSubmit={(event) => {
              event.preventDefault()
              void handleTestVoicePlugin()
            }}
          >
            <label className="field voice-plugin-test-query">
              <span>模拟语音口令</span>
              <input
                type="text"
                value={voiceTestQuery}
                onChange={(event) => {
                  setVoiceTestQuery(event.target.value)
                  setVoiceTestResult(null)
                }}
                placeholder="例如：打个招呼"
                spellCheck={false}
              />
            </label>
            <label className="field voice-plugin-test-scope">
              <span>测试范围</span>
              <select
                value={voiceTestScope}
                onChange={(event) => setVoiceTestScope(event.target.value)}
              >
                <option value="">全部已启用插件</option>
                {voicePlugins.map((plugin) => (
                  <option key={plugin.id} value={plugin.id}>
                    {plugin.name || plugin.id}
                    {plugin.enabled ? '' : '（已停用）'}
                  </option>
                ))}
              </select>
            </label>
            <button
              type="submit"
              className="btn btn-primary"
              disabled={voiceTestBusy || !voiceTestQuery.trim()}
            >
              {voiceTestBusy ? '测试中…' : '测试语音指令'}
            </button>
          </form>
          {voiceTestResult ? (
            <p
              className={cx(
                'voice-plugin-test-result',
                voiceTestResult.kind === 'success'
                  ? 'is-ok'
                  : voiceTestResult.kind === 'error'
                    ? 'is-error'
                    : 'is-info',
              )}
              role="status"
            >
              {voiceTestResult.text}
            </p>
          ) : (
            <p className="field-hint voice-plugin-test-hint">
              选择“全部已启用插件”时会按顺序查找所有已启用的插件，跨插件情景模式与设备组也会参与匹配；也可以只测试某一个插件。
            </p>
          )}
        </div>
          </div>
        ) : null}
      </section>

      <section className="settings-section" hidden={settingsCategory !== 'ai'}>
        <div className="section-heading">
          <div>
            <h2>AI 自动选歌与智能推荐</h2>
            <p>
              填写支持 OpenAI 格式的 AI 服务后，可以在语音自动下载前让 AI 帮我们挑选最匹配的歌曲，还可以按计划推荐热门歌曲并保存到“智能推荐”文件夹。
            </p>
          </div>
          <span className={cx('state-pill', form.aiSelectEnabled && 'is-ok')}>
            {form.aiSelectEnabled ? '已启用' : '未启用'}
          </span>
        </div>
        <div className="form-grid">
          <label className="field">
            <span>AI 接口地址</span>
            <input
              type="url"
              value={form.aiApiUrl}
              onChange={(event) => update('aiApiUrl', event.target.value)}
              placeholder="https://api.openai.com/v1/chat/completions"
              spellCheck={false}
            />
            <small>填写完整的接口地址；如果只填到 /v1，会自动补全后面的地址。</small>
          </label>
          <label className="field">
            <span>模型名称</span>
            <input
              type="text"
              value={form.aiModel}
              onChange={(event) => update('aiModel', event.target.value)}
              placeholder="例如：gpt-4o-mini、deepseek-chat"
              spellCheck={false}
            />
            <small>填写服务提供方要求的模型名称。</small>
          </label>
          <label className="field">
            <span>
              接口密钥
              {settings.ai_api_key_set ? <em className="saved-mark">已保存</em> : null}
            </span>
            <input
              type="password"
              value={form.aiApiKey}
              onChange={(event) => update('aiApiKey', event.target.value)}
              placeholder={settings.ai_api_key_set ? '留空保持不变' : '输入接口密钥（本地模型可留空）'}
              autoComplete="new-password"
              spellCheck={false}
            />
            <small>接口密钥只保存在这台设备上，保存后不会在页面上显示。</small>
          </label>
        </div>
        <div className="ai-test-row">
          <button
            type="button"
            className="btn btn-outline"
            onClick={() => void handleTestAI()}
            disabled={aiTesting}
          >
            <IconCheck size={16} />
            {aiTesting ? '检测中…' : '检测'}
          </button>
          {aiTestResult ? (
            <span className={cx('ai-test-result', aiTestResult.kind === 'success' ? 'is-ok' : 'is-error')} role="status">
              {aiTestResult.text}
            </span>
          ) : (
            <span className="field-hint">
              检测会使用当前填写的接口地址、模型名称和接口密钥（留空时使用已保存的值）发送一条短消息。
            </span>
          )}
        </div>
        <label className="toggle-field">
          <input
            type="checkbox"
            checked={form.aiSelectEnabled}
            onChange={(event) => update('aiSelectEnabled', event.target.checked)}
          />
          <span>
            <strong>启用 AI 自动选歌</strong>
            <small>
              仅影响语音口令触发的自动搜索下载：AI 会从候选中选出最匹配歌曲并优先尝试下载；AI 暂时不可用时会改用本地规则挑选，AI 明确表示没有合适歌曲时不会下载。
            </small>
          </span>
        </label>
        <div className="ai-recommend-block">
          <div className="section-heading">
            <div>
              <h3>AI推荐主题</h3>
              <p>
                每个主题独立设置个人喜好、下载目录、定时周期、是否启用定时和语音唤醒命令；AI 推荐主题对应的歌单会在歌单列表中显示 AI 标识，不重复出现在本地文件夹歌单列表中，请在此处统一修改主题、更换下载目录或刷新歌单。
              </p>
            </div>
            <button type="button" className="btn btn-outline" onClick={openCreateThemeDialog}>
              <IconPlus size={15} />
              新增主题
            </button>
          </div>
          {form.aiRecommendThemes.length === 0 ? (
            <p className="field-hint theme-empty-hint">还没有 AI 推荐主题，点击“新增主题”创建。</p>
          ) : (
            <div className="recommend-theme-list">
              {form.aiRecommendThemes.map((theme, index) => (
                <div className="recommend-theme-item" key={theme.id}>
                  <div className="recommend-theme-summary">
                    <div className="recommend-theme-title">
                      <strong>#{index + 1} {theme.name || '未命名主题'}</strong>
                      <span className={cx('theme-status-pill', theme.schedule_enabled && 'is-on')}>
                        {theme.schedule_enabled ? '定时已启用' : '定时未启用'}
                      </span>
                    </div>
                    <div className="recommend-theme-meta">
                      <span>下载目录：{theme.directory || '未设置'}</span>
                      <span>定时计划：{formatThemeSchedule(theme)}</span>
                      <span title={theme.created_at || undefined}>
                        创建时间：{theme.created_at ? formatDateTime(theme.created_at) : '未记录'}
                      </span>
                      <span title={theme.last_refreshed_at || undefined}>
                        最后刷新时间：{theme.last_refreshed_at ? formatDateTime(theme.last_refreshed_at) : '尚未刷新'}
                      </span>
                      <span>每次 {theme.count} 首</span>
                      <span>语音命令：{theme.voice_command || '未设置'}</span>
                      {theme.keywords ? <span>个人喜好：{theme.keywords}</span> : null}
                    </div>
                  </div>
                  <div className="recommend-theme-actions">
                    <button
                      type="button"
                      className="btn btn-ghost"
                      onClick={() => void handleRefreshRecommend(theme.id)}
                      disabled={Boolean(recommendBusy) || saving}
                    >
                      <IconRefresh
                        size={15}
                        className={recommendBusy === theme.id ? 'spin' : undefined}
                      />
                      {recommendBusy === theme.id ? '刷新中…' : '立即刷新'}
                    </button>
                    <button
                      type="button"
                      className="btn btn-outline"
                      onClick={() => openEditThemeDialog(theme)}
                      disabled={Boolean(recommendBusy)}
                    >
                      修改
                    </button>
                    <button
                      type="button"
                      className="btn btn-ghost theme-remove"
                      onClick={() => openDeleteThemeDialog(theme)}
                      disabled={Boolean(recommendBusy)}
                    >
                      <IconTrash size={15} />
                      删除
                    </button>
                  </div>
                </div>
              ))}
            </div>
          )}
          <div className="recommend-actions">
            <button
              type="button"
              className="btn btn-outline"
              onClick={() => void handleRefreshRecommend()}
              disabled={Boolean(recommendBusy) || saving || form.aiRecommendThemes.length === 0}
            >
              <IconRefresh size={16} className={recommendBusy === 'all' ? 'spin' : undefined} />
              {recommendBusy === 'all' ? '推荐刷新中…' : '立即刷新全部主题'}
            </button>
            <span className="field-hint">
              会先自动保存当前设置，再调用已配置的 AI 接口并下载到各主题目录，可能需要几分钟。语音说“刷新智能推荐歌单”也会刷新全部主题。
            </span>
          </div>
        </div>
      </section>

      <section className="settings-section" hidden={settingsCategory !== 'network'}>
        <div className="section-heading">
          <div>
            <h2>在线搜歌与网络</h2>
            <p>内置网易云搜索与播放，也可以在上方安装 MusicFree 插件扩展更多音源；需要时可以为它们配置网络代理。</p>
          </div>
          <span className="state-pill is-ok">
            网易云 · 内置{enabledPluginCount > 0 ? ` + ${enabledPluginCount} 个插件` : ''}
          </span>
        </div>
        <label className="field">
          <span>网络代理（可选）</span>
          <input
            type="text"
            value={form.proxy}
            onChange={(event) => update('proxy', event.target.value)}
            placeholder="http://127.0.0.1:7890"
            spellCheck={false}
          />
          <small>仅影响在线搜歌与在线音频代理，留空表示直连。</small>
        </label>
      </section>

      <section className="settings-section" hidden={settingsCategory !== 'logs'}>
        <div className="section-heading">
          <div>
            <h2>系统日志归档</h2>
            <p>配置系统操作日志的定时归档周期，手动归档当前日志，并前往归档日志页面检索、筛选和下载历史记录。</p>
          </div>
          <span className={cx('state-pill', logArchiveEnabled ? 'is-ok' : 'is-warn')}>
            {logArchiveEnabled
              ? `每 ${settings.log_archive_interval_days || 7} 天自动归档`
              : '定时归档已关闭'}
          </span>
        </div>
        {logArchiveError ? (
          <p className="field-error" role="alert">
            {logArchiveError}
          </p>
        ) : null}
        <div className="logs-archive-settings settings-log-archive-settings">
          <label className="toggle-field logs-archive-toggle">
            <input
              type="checkbox"
              checked={logArchiveEnabled}
              onChange={(event) => setLogArchiveEnabled(event.target.checked)}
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
              value={logArchiveInterval}
              onChange={(event) => setLogArchiveInterval(event.target.value)}
              disabled={!logArchiveEnabled || logArchiveSaving}
            />
          </label>
          <button
            type="button"
            className="btn btn-primary"
            onClick={() => void saveLogArchiveSettings()}
            disabled={!logArchiveDirty || logArchiveSaving}
          >
            {logArchiveSaving ? '保存中…' : '保存归档设置'}
          </button>
          <span className="logs-archive-last">
            最近归档：
            {logArchives[0]?.created_at || settings.log_archive_last_run
              ? formatDateTime(logArchives[0]?.created_at || settings.log_archive_last_run || '')
              : '暂无'}
          </span>
        </div>
        <div className="security-block-actions settings-log-archive-actions">
          <button
            type="button"
            className="btn btn-outline"
            onClick={() => void archiveLogsNow()}
            disabled={logArchiveBusy}
          >
            {logArchiveBusy ? '归档中…' : '归档当前日志'}
          </button>
          <button
            type="button"
            className="btn btn-primary"
            onClick={() => onOpenLogs?.('archive')}
            disabled={!onOpenLogs}
          >
            检索归档日志
          </button>
          <button
            type="button"
            className="btn btn-ghost"
            onClick={() => onOpenLogs?.('current')}
            disabled={!onOpenLogs}
          >
            查看当前日志
          </button>
          <span className="field-hint">
            归档会把当前全部日志保存为一份独立文件，并清空当前日志列表；可以下载为表格（CSV）或数据文件（JSON / JSONL）。
          </span>
        </div>
        <div className="security-block">
          <div className="security-block-head">
            <div>
              <strong>归档记录</strong>
              <span>
                已有 {logArchives.length} 份归档；可在「系统日志 → 归档日志」中按关键字、类型、状态和日期检索。
              </span>
            </div>
            <button
              type="button"
              className="btn btn-ghost"
              onClick={() => void loadLogArchives(true)}
              disabled={logArchivesLoading}
            >
              <IconRefresh size={15} className={logArchivesLoading ? 'spin' : undefined} />
              {logArchivesLoading ? '刷新中…' : '刷新归档'}
            </button>
          </div>
          {logArchivesError ? (
            <p className="field-error" role="alert">
              {logArchivesError}
            </p>
          ) : logArchivesLoading && logArchives.length === 0 ? (
            <p className="field-hint">正在加载归档记录…</p>
          ) : logArchives.length === 0 ? (
            <p className="field-hint">还没有归档日志，点击“归档当前日志”可生成第一份归档。</p>
          ) : (
            <>
              <div className="logs-archive-list">
                {logArchives.slice(0, 5).map((archive) => (
                  <article className="logs-archive-item" key={archive.id}>
                    <div className="logs-archive-item-main">
                      <strong>{archive.id}</strong>
                      <span>{formatDateTime(archive.created_at)}</span>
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
                        表格（CSV）
                      </a>
                      <a
                        className="btn btn-ghost"
                        href={api.auditArchiveDownloadUrl(archive.id, 'json')}
                        download
                      >
                        数据（JSON）
                      </a>
                    </div>
                  </article>
                ))}
              </div>
              {logArchives.length > 5 ? (
                <p className="field-hint">
                  仅显示最近 5 份归档，完整列表和日志检索请前往「归档日志」页面。
                </p>
              ) : null}
            </>
          )}
        </div>
      </section>

      <section className="settings-section about-section" hidden={settingsCategory !== 'about'}>
        <div className="section-heading">
          <div>
            <h2>关于 MiniHomeMusic</h2>
            <p>把音乐库、在线搜歌、小爱音箱控制和网页界面都装在一个程序里，拷贝到电脑或 NAS 上就能使用，不用另外安装其他软件。</p>
          </div>
        </div>
        <label className="field upgrade-url-field">
          <span>升级来源</span>
          <input
            type="url"
            value={form.upgradeUrl}
            onChange={(event) => update('upgradeUrl', event.target.value)}
            placeholder={DEFAULT_UPGRADE_URL}
            spellCheck={false}
          />
          <small>
            默认使用 {DEFAULT_UPGRADE_URL}。也可以填写发布页面或自建的版本清单地址（版本清单和升级文件放在同一文件夹）；检查更新和下载会使用“在线与网络”中的代理设置，保存后生效。
          </small>
        </label>
        <dl className="about-grid">
          <div>
            <dt>版本</dt>
            <dd>v{normalizeVersion(system.version)}</dd>
          </div>
          <div>
            <dt>服务地址</dt>
            <dd>{system.bind}:{system.port}</dd>
          </div>
          <div>
            <dt>设置文件</dt>
            <dd>{system.config_path}</dd>
          </div>
          <div>
            <dt>音乐目录</dt>
            <dd>{system.music_path}</dd>
          </div>
        </dl>
        <p className="about-note">
          <IconCheck size={15} />
          不需要安装其他运行环境或额外组件，也不用单独部署网页服务，下载后就能直接使用。
        </p>
        <div className="update-panel">
          <div className="update-panel-head">
            <div>
              <strong>检查更新与一键升级</strong>
              <span>升级会自动下载新版程序并替换当前版本，完成后自动重启，重启后可能需要重新登录。</span>
            </div>
            <button
              type="button"
              className="btn btn-outline"
              onClick={() => void handleCheckUpdate(true)}
              disabled={updateChecking || upgradeRunning}
            >
              <IconRefresh size={15} className={updateChecking ? 'spin' : undefined} />
              {updateChecking ? '检查中…' : '检查更新'}
            </button>
          </div>
          {updateCheckError ? (
            <p className="field-error" role="alert">
              {updateCheckError}
            </p>
          ) : null}
          {updateCheckResult ? (
            <>
              {updateCheckResult.update_available ? (
                <div className="update-release">
                  <div className="update-release-head">
                    <div>
                      <strong>发现新版本 v{updateAvailableVersion}</strong>
                      {updateCheckResult.release?.published_at ? (
                        <span>发布于 {formatDateTime(updateCheckResult.release.published_at)}</span>
                      ) : null}
                    </div>
                    {updateCheckResult.release?.page_url ? (
                      <a
                        className="update-release-link"
                        href={updateCheckResult.release.page_url}
                        target="_blank"
                        rel="noreferrer"
                      >
                        查看发布页
                      </a>
                    ) : null}
                  </div>
                  {updateCheckResult.release?.notes ? (
                    <div className="update-notes">{updateCheckResult.release.notes}</div>
                  ) : null}
                  <div className="update-release-actions">
                    <button
                      type="button"
                      className="btn btn-primary"
                      onClick={() => void startUpgrade()}
                      disabled={updateChecking || upgradeRunning}
                    >
                      {upgradeRunning ? '升级中…' : '立即升级'}
                    </button>
                    <span className="update-hint">
                      升级会自动替换当前程序并重启；程序所在的文件夹需要有写入权限，重启后可能需要重新登录。
                    </span>
                  </div>
                </div>
              ) : (
                <p className="update-latest">
                  当前已是最新版本 v{updateLatestVersion || normalizeVersion(system.version)}
                </p>
              )}
              {updateDownloadAssets.length > 0 ? (
                <div className="update-downloads">
                  <div className="update-downloads-head">
                    <strong>
                      {updateCheckResult.update_available
                        ? `新版本 v${updateAvailableVersion}`
                        : `当前版本 v${updateLatestVersion || normalizeVersion(system.version)}`}
                      升级包下载地址
                      {updateCheckResult.platform ? `（${updateCheckResult.platform}）` : ''}
                    </strong>
                    <span>
                      {updateCheckResult.update_available
                        ? '可手动下载后使用下方“手动上传升级包”功能完成升级。'
                        : '可手动下载保存；也可在下方“手动上传升级包”中上传该文件重新安装当前版本。'}
                    </span>
                  </div>
                  {updateDownloadAssets.map((asset) => (
                    <div className="update-download-asset" key={`${asset.name}-${asset.url}`}>
                      <div className="update-download-info">
                        <span className="update-download-name">{asset.name}</span>
                        {typeof asset.size === 'number' && asset.size > 0 ? (
                          <span className="update-download-size">{formatBytes(asset.size)}</span>
                        ) : null}
                      </div>
                      <code className="update-download-url">{asset.url}</code>
                      {asset.sha256 ? (
                        <div className="update-download-hash">
                          <span>文件校验码</span>
                          <code>{asset.sha256}</code>
                        </div>
                      ) : null}
                      <div className="update-download-actions">
                        <a
                          className="btn btn-outline"
                          href={asset.url}
                          target="_blank"
                          rel="noreferrer"
                        >
                          打开下载地址
                        </a>
                        <button
                          type="button"
                          className="btn btn-outline"
                          onClick={() => void copyUpdateUrl(asset.url)}
                        >
                          复制地址
                        </button>
                      </div>
                    </div>
                  ))}
                </div>
              ) : null}
            </>
          ) : null}
          {updateCheckResult && updateCurrentNotes ? (
            <div className="update-current">
              <div className="update-release-head">
                <div>
                  <strong>当前版本 v{updateCurrentVersion} 更新内容</strong>
                  {updateCheckResult.current_release?.published_at ? (
                    <span>
                      发布于 {formatDateTime(updateCheckResult.current_release.published_at)}
                    </span>
                  ) : null}
                </div>
              </div>
              <div className="update-notes">{updateCurrentNotes}</div>
            </div>
          ) : null}
          {upgrade ? (
            <div className={cx('update-progress', `is-${upgrade.phase}`)} role="status">
              <div className="update-progress-head">
                <strong>
                  {upgrade.phase === 'done'
                    ? '升级完成'
                    : upgrade.phase === 'error'
                      ? '升级失败'
                      : upgrade.phase === 'restarting'
                        ? '正在重启'
                        : '升级进行中'}
                </strong>
                {upgrade.phase === 'downloading' ? (
                  <span>
                    {updatePercent}%{updateDownloadText ? ` · ${updateDownloadText}` : ''}
                  </span>
                ) : null}
              </div>
              <p className="update-progress-text">{updateStatusText}</p>
              {showUpdateProgressBar ? (
                <div className="update-bar" aria-hidden="true">
                  <span style={{ width: `${updatePercent}%` }} />
                </div>
              ) : null}
              {upgrade.error ? (
                <p className="field-error" role="alert">
                  {upgrade.error}
                </p>
              ) : null}
              {upgrade.phase === 'error' ? (
                <div className="update-progress-actions">
                  <button
                    type="button"
                    className="btn btn-primary"
                    onClick={() => void startUpgrade()}
                    disabled={updateChecking || upgradeRunning}
                  >
                    重试升级
                  </button>
                  <button
                    type="button"
                    className="btn btn-outline"
                    onClick={() => window.location.reload()}
                  >
                    刷新页面
                  </button>
                </div>
              ) : null}
              {upgrade.phase === 'done' ? (
                <div className="update-progress-actions">
                  <button
                    type="button"
                    className="btn btn-outline"
                    onClick={() => window.location.reload()}
                  >
                    立即刷新页面
                  </button>
                </div>
              ) : null}
              {upgrade.phase === 'restarting' && updateManualRefresh ? (
                <div className="update-progress-actions">
                  <button
                    type="button"
                    className="btn btn-outline"
                    onClick={() => window.location.reload()}
                  >
                    手动刷新页面
                  </button>
                </div>
              ) : null}
            </div>
          ) : null}
          <div className="update-upload">
            <div className="update-panel-head">
              <div>
                <strong>手动上传升级包</strong>
                <span>
                  可手动下载升级包后在此上传，校验通过会替换程序并自动重启；无需先点击“检查更新”。
                </span>
              </div>
            </div>
            <div className="update-upload-controls">
              <input
                ref={updateUploadInputRef}
                type="file"
                onChange={handleUploadFileNameChange}
                disabled={updateUploadBusy || upgradeRunning}
                aria-label="选择升级包文件"
              />
              <button
                type="button"
                className="btn btn-primary"
                onClick={() => void handleUploadUpgrade()}
                disabled={updateUploadBusy || upgradeRunning || !updateUploadFile}
              >
                {updateUploadBusy ? '上传中…' : '上传并升级'}
              </button>
            </div>
            {updateUploadFile ? (
              <p className="update-upload-file">
                已选择：{updateUploadFile.name}（{formatBytes(updateUploadFile.size)}）
              </p>
            ) : null}
            {updateUploadError ? (
              <p className="field-error" role="alert">
                {updateUploadError}
              </p>
            ) : null}
          </div>
        </div>
        <div className="changelog-panel">
          <div className="update-panel-head">
            <div>
              <strong>更新记录</strong>
              <span>查看每个版本更新了哪些内容。</span>
            </div>
            <button
              type="button"
              className="btn btn-outline"
              onClick={toggleSystemChangelog}
              disabled={changelogLoading}
            >
              {changelogLoading ? '加载中…' : changelogOpen ? '收起更新记录' : '查看更新记录'}
            </button>
          </div>
          {changelogError ? (
            <p className="field-error" role="alert">
              {changelogError}
            </p>
          ) : null}
          {changelogOpen ? (
            changelogData?.found && changelogData.content ? (
              <div className="changelog-content">{renderChangelogContent(changelogData.content)}</div>
            ) : changelogData ? (
              <p className="field-hint">未找到安装目录下的 update.md。</p>
            ) : null
          ) : null}
        </div>
        <div className="about-actions">
          <button
            type="button"
            className="btn btn-outline"
            onClick={() => void openDiagnosticLog('download')}
          >
            下载诊断日志
          </button>
          <button
            type="button"
            className="btn btn-ghost"
            onClick={() => void openDiagnosticLog('view')}
          >
            查看最近日志
          </button>
          <span className="about-actions-note">
            日志中的密码、登录信息和密钥等敏感内容已隐藏；链接生成后 15 分钟内有效。
          </span>
        </div>
      </section>
        </div>
      </div>

      {voiceEditorMode ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            closeVoicePluginDialog()
          }}
        >
          <div
            className="modal-card voice-plugin-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="voice-plugin-dialog-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="voice-plugin-dialog-title">
              {voiceEditorMode === 'create' ? '新增语音插件' : '编辑语音插件'}
            </h3>
            <p>
              插件在这台设备上运行，可以根据语音口令返回文字结果；保存后立即生效。启用状态和插件标识保持当前设置不变。
            </p>
            <div className="voice-plugin-editor">
              <div className="voice-plugin-editor-toolbar">
                <label
                  className={cx(
                    'btn btn-outline plugin-upload-btn',
                    voiceEditorBusy && 'is-disabled',
                  )}
                >
                  {voiceEditorFileLabel ? `已选择：${voiceEditorFileLabel}` : '从文件读取'}
                  <input
                    type="file"
                    accept=".js,.cjs,application/javascript,text/javascript"
                    onChange={(event) => void handleVoiceEditorFile(event)}
                    disabled={voiceEditorBusy}
                  />
                </label>
                <button
                  type="button"
                  className="btn btn-ghost"
                  onClick={fillVoiceExample}
                  disabled={voiceEditorBusy}
                >
                  填入示例
                </button>
              </div>
              <label className="field">
                <span>插件文件名（可选）</span>
                <input
                  type="text"
                  value={voiceFileName}
                  onChange={(event) => {
                    setVoiceFileName(event.target.value)
                    setVoiceEditorError('')
                  }}
                  placeholder="例如：my-voice-plugin.js"
                  spellCheck={false}
                  disabled={voiceEditorBusy}
                />
                <small>
                  {voiceEditorMode === 'edit'
                    ? '文件名仅用于列表展示和默认插件名称；留空会保留原值。'
                    : '文件名仅用于列表展示和默认插件名称；留空会自动生成。'}
                </small>
              </label>
              {!voiceEditorTarget?.builtin ? (
                <label className="field">
                  <span>版本检查 URL（可选）</span>
                  <input
                    type="url"
                    value={voiceCheckUrl}
                    onChange={(event) => {
                      setVoiceCheckUrl(event.target.value)
                      setVoiceEditorError('')
                    }}
                    placeholder="https://example.com/my-voice-plugin.json"
                    spellCheck={false}
                    disabled={voiceEditorBusy}
                  />
                  <small>
                    用户安装的插件可填写版本检查地址。该地址可以直接返回最新版 .js 插件脚本，也可以返回 JSON 版本信息（例如{' '}
                    <code>{'{ "version": "1.2.0", "url": "https://example.com/my-voice-plugin.js", "notes": "更新说明" }'}</code>
                    ）。检测到更高版本后，插件列表会出现“升级”按钮。
                  </small>
                </label>
              ) : null}
              <label className="field">
                <span>插件内容（JavaScript）</span>
                <textarea
                  rows={18}
                  value={voiceScript}
                  onChange={(event) => {
                    setVoiceScript(event.target.value)
                    setVoiceEditorError('')
                  }}
                  placeholder="module.exports = { name: '我的语音插件', commands: [...] }"
                  spellCheck={false}
                  disabled={voiceEditorBusy}
                />
                <small>
                  支持用 commands 中的 match（完整口令或匹配规则）与 prefix（前缀口令，后面的内容通过 ctx.arg
                  获取）定义口令；handler 返回的文字会作为执行结果。
                </small>
              </label>
              <details className="advanced-details voice-plugin-help">
                <summary>插件开发说明</summary>
                <div className="voice-plugin-help-body">
                  handler 内可用字段与方法：<code>ctx.rawQuery</code>、<code>ctx.query</code>、
                  <code>ctx.arg</code>、<code>ctx.device</code>（did / device_id / name / hardware）、
                  <code>ctx.plugin</code>（id / name）、<code>ctx.config</code>（插件配置值，别名
                  <code>ctx.variables</code>）、<code>ctx.exec(program, args?, options?)</code>、
                  <code>ctx.execShell(command, options?)</code>、
                  <code>ctx.http.request(options)</code>、<code>ctx.http.get(url, options?)</code>、
                  <code>ctx.http.post(url, body?, options?)</code>、<code>ctx.log(...)</code>。
                  脚本顶层可用 <code>userVariables</code> 声明配置项，通过
                  <code>timeout_ms</code> 配置执行超时时间，通过 <code>help</code> 提供插件详情页的
                  “配置帮助”内容。
                </div>
              </details>
              {voiceEditorError ? (
                <p className="field-error" role="alert">
                  {voiceEditorError}
                </p>
              ) : null}
              <div className="modal-actions">
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={closeVoicePluginDialog}
                  disabled={voiceEditorBusy}
                >
                  取消
                </button>
                <button
                  type="button"
                  className="btn btn-primary"
                  onClick={() => void saveVoicePluginDialog()}
                  disabled={voiceEditorBusy}
                >
                  {voiceEditorBusy
                    ? '保存中…'
                    : voiceEditorMode === 'create'
                      ? '保存插件'
                      : '保存修改'}
                </button>
              </div>
            </div>
          </div>
        </div>
      ) : null}

      {voiceSharedSceneDialogMode ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            closeVoiceSharedSceneDialog()
          }}
        >
          <div
            className="modal-card voice-shared-scene-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="voice-shared-scene-dialog-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="voice-shared-scene-dialog-title">
              {voiceSharedSceneDialogMode === 'create'
                ? '添加跨插件情景模式'
                : '编辑跨插件情景模式'}
            </h3>
            <p>
              每一步都是一条语音指令，可以分别交给不同插件执行，也可以引用跨插件设备组；可添加多个别名，说情景模式名称或任分别名都能触发；每个步骤可设置时间段前置条件，只有符合条件时才执行；保存后直接说情景模式名称即可依次执行，也可另行配置退出时执行的动作（可选）。
            </p>
            <div className="voice-plugin-scene-form voice-shared-scene-form">
              <label className="field voice-plugin-scene-name-field">
                <span>情景模式名称</span>
                <input
                  type="text"
                  value={voiceSharedSceneDraftName}
                  onChange={(event) => {
                    setVoiceSharedSceneDraftName(event.target.value)
                    setVoiceSharedSceneDialogError('')
                  }}
                  placeholder="例如：回家模式"
                  spellCheck={false}
                  autoFocus
                  disabled={Boolean(voiceSharedBusy)}
                />
              </label>
              <div className="voice-plugin-scene-aliases-editor">
                <span className="voice-plugin-scene-aliases-label">情景模式别名（可选）</span>
                <p className="field-hint">
                  可以添加多个别名，说情景模式名称或任分别名都能触发该情景模式；“退出 + 别名”同样会触发退出动作。
                </p>
                <div className="voice-plugin-scene-alias-input-row">
                  <input
                    type="text"
                    value={voiceSharedSceneDraftAliasInput}
                    onChange={(event) => {
                      setVoiceSharedSceneDraftAliasInput(event.target.value)
                      setVoiceSharedSceneDialogError('')
                    }}
                    onKeyDown={(event) => {
                      if (event.key === 'Enter') {
                        event.preventDefault()
                        handleAddVoiceSharedSceneDraftAlias()
                      }
                    }}
                    placeholder="例如：看电影、影院模式（多个可用逗号 / 顿号分隔）"
                    spellCheck={false}
                    disabled={Boolean(voiceSharedBusy)}
                  />
                  <button
                    type="button"
                    className="btn btn-outline"
                    onClick={handleAddVoiceSharedSceneDraftAlias}
                    disabled={Boolean(voiceSharedBusy)}
                  >
                    添加别名
                  </button>
                </div>
                {voiceSharedSceneDraftAliases.length > 0 ? (
                  <div className="voice-plugin-scene-alias-chips">
                    {voiceSharedSceneDraftAliases.map((alias, aliasIndex) => (
                      <span
                        className="voice-plugin-scene-alias-chip"
                        key={`${alias}-${aliasIndex}`}
                      >
                        {alias}
                        <button
                          type="button"
                          className="voice-plugin-scene-alias-remove"
                          onClick={() => handleRemoveVoiceSharedSceneDraftAlias(aliasIndex)}
                          disabled={Boolean(voiceSharedBusy)}
                          aria-label={`移除别名「${alias}」`}
                        >
                          ×
                        </button>
                      </span>
                    ))}
                  </div>
                ) : null}
              </div>
              <VoiceSceneStepEditor
                steps={voiceSharedSceneDraftSteps}
                inputValue={voiceSharedSceneDraftStepInput}
                fieldLabel="语音指令步骤"
                inputPlaceholder="例如：打开客厅灯（可以是任意插件的口令）"
                ariaPrefix="跨插件情景模式"
                emptyHint="还没有添加步骤，请逐条填写指令并点击“添加步骤”。"
                hint="添加步骤后可勾选“仅在时间段内执行（前置条件）”，例如只在 08:00 至 22:00 之间执行该步骤（24 小时制 HH:MM）；结束时间早于开始时间表示跨越午夜。"
                disabled={Boolean(voiceSharedBusy)}
                onInputChange={(value) => {
                  setVoiceSharedSceneDraftStepInput(value)
                  setVoiceSharedSceneDialogError('')
                }}
                onAddStep={handleAddVoiceSharedSceneDraftStep}
                onChangeCommand={handleEditVoiceSharedSceneDraftStep}
                onToggleCondition={handleToggleVoiceSharedSceneDraftStepCondition}
                onChangeCondition={handleEditVoiceSharedSceneDraftStepCondition}
                onMoveStep={handleMoveVoiceSharedSceneDraftStep}
                onRemoveStep={handleRemoveVoiceSharedSceneDraftStep}
              />
              <div className="voice-plugin-scene-exit-section">
                <strong className="voice-plugin-scene-exit-title">
                  退出情景模式时执行的动作（可选）
                </strong>
                <p className="field-hint">
                  默认不执行任何动作。对音箱说“退出 + 情景名”（如“退出观影模式”，也可使用“关闭 /
                  停止 / 结束 / 取消”）时会依次执行这里的退出动作。
                </p>
                <VoiceSceneStepEditor
                  steps={voiceSharedSceneExitDraftSteps}
                  inputValue={voiceSharedSceneExitDraftStepInput}
                  fieldLabel="退出动作步骤"
                  inputPlaceholder="例如：打开客厅灯"
                  ariaPrefix="退出动作"
                  emptyHint="未配置退出动作：退出情景模式时不执行任何动作。"
                  hint="退出动作同样可勾选时间段前置条件（24 小时制 HH:MM）；不满足条件时跳过该退出动作。"
                  disabled={Boolean(voiceSharedBusy)}
                  onInputChange={(value) => {
                    setVoiceSharedSceneExitDraftStepInput(value)
                    setVoiceSharedSceneDialogError('')
                  }}
                  onAddStep={handleAddVoiceSharedSceneExitDraftStep}
                  onChangeCommand={handleEditVoiceSharedSceneExitDraftStep}
                  onToggleCondition={handleToggleVoiceSharedSceneExitDraftStepCondition}
                  onChangeCondition={handleEditVoiceSharedSceneExitDraftStepCondition}
                  onMoveStep={handleMoveVoiceSharedSceneExitDraftStep}
                  onRemoveStep={handleRemoveVoiceSharedSceneExitDraftStep}
                />
              </div>
              {voiceSharedSceneDialogError ? (
                <p className="field-error" role="alert">
                  {voiceSharedSceneDialogError}
                </p>
              ) : null}
              <div className="modal-actions">
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={closeVoiceSharedSceneDialog}
                  disabled={Boolean(voiceSharedBusy)}
                >
                  取消
                </button>
                <button
                  type="button"
                  className="btn btn-primary"
                  onClick={handleSaveVoiceSharedSceneDialog}
                  disabled={Boolean(voiceSharedBusy)}
                >
                  {voiceSharedBusy === 'scenes'
                    ? '保存中…'
                    : voiceSharedSceneDialogMode === 'create'
                      ? '添加情景模式'
                      : '保存修改'}
                </button>
              </div>
            </div>
          </div>
        </div>
      ) : null}

      {voiceSharedSceneDeleteTarget ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            closeVoiceSharedSceneDeleteDialog()
          }}
        >
          <div
            className="modal-card"
            role="dialog"
            aria-modal="true"
            aria-labelledby="voice-shared-scene-delete-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="voice-shared-scene-delete-title">删除跨插件情景模式</h3>
            <p>
              确定删除跨插件情景模式「{voiceSharedSceneDeleteTarget}」吗？删除后说该情景名称将不再依次执行这些指令。
            </p>
            <div className="modal-actions">
              <button
                type="button"
                className="btn btn-outline"
                onClick={closeVoiceSharedSceneDeleteDialog}
                disabled={Boolean(voiceSharedBusy)}
              >
                取消
              </button>
              <button
                type="button"
                className="btn btn-danger"
                onClick={handleConfirmRemoveVoiceSharedScene}
                disabled={Boolean(voiceSharedBusy)}
              >
                {voiceSharedBusy === 'scenes' ? '删除中…' : '删除'}
              </button>
            </div>
          </div>
        </div>
      ) : null}

      {themeDialogMode && themeDraft ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            closeThemeDialog()
          }}
        >
          <div
            className="modal-card theme-edit-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="theme-dialog-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="theme-dialog-title">{themeDialogMode === 'create' ? '新增 AI 推荐主题' : '修改 AI 推荐主题'}</h3>
            <p>每个主题独立设置下载目录、定时周期、个人喜好与语音唤醒命令，保存设置后生效。</p>
            <div className="theme-dialog-form">
              <div className="form-grid">
                <label className="field">
                  <span>主题名称</span>
                  <input
                    type="text"
                    value={themeDraft.name}
                    onChange={(event) => updateThemeDraft('name', event.target.value)}
                    placeholder="例如：轻音乐"
                    spellCheck={false}
                    autoFocus
                  />
                  <small>修改主题名称时，下载目录与语音唤醒命令会自动同步更新。</small>
                </label>
                <label className="field">
                  <span>个人喜好信息</span>
                  <input
                    type="text"
                    value={themeDraft.keywords}
                    onChange={(event) => updateThemeDraft('keywords', event.target.value)}
                    placeholder="例如：钢琴、久石让、放松、90年代"
                    spellCheck={false}
                  />
                  <small>用于引导 AI 在该主题下的推荐方向，留空则按主题名称推荐。</small>
                </label>
                <label className="field">
                  <span>下载目录</span>
                  <input
                    type="text"
                    value={themeDraft.directory}
                    onChange={(event) => updateThemeDraft('directory', event.target.value)}
                    placeholder="默认与主题名称相同，例如：轻音乐"
                    spellCheck={false}
                  />
                  <small>相对于音乐目录，默认与主题名称相同；每个主题目录需不同。</small>
                </label>
                <label className="field">
                  <span>每次推荐数量</span>
                  <input
                    type="number"
                    min={1}
                    max={30}
                    value={themeDraft.count}
                    onChange={(event) =>
                      updateThemeDraft('count', Number.parseInt(event.target.value, 10) || 0)
                    }
                  />
                  <small>每次最多 30 首；已缓存的同歌名/歌手歌曲不会重复下载。</small>
                </label>
                <label className="field">
                  <span>语音唤醒命令</span>
                  <input
                    type="text"
                    value={themeDraft.voice_command}
                    onChange={(event) => updateThemeDraft('voice_command', event.target.value)}
                    placeholder={`例如：刷新本地${themeDraft.name || '轻音乐'}`}
                    spellCheck={false}
                  />
                  <small>对音箱说该命令即可单独刷新此主题；各主题命令不能重复。</small>
                </label>
                <div className="field schedule-field">
                  <span>定时时间</span>
                  <div className="theme-schedule-row">
                    <input
                      type="text"
                      value={themeDraft.schedule_time}
                      onChange={(event) => updateThemeDraft('schedule_time', event.target.value)}
                      placeholder="08:00"
                      spellCheck={false}
                    />
                    <label className="plugin-toggle schedule-toggle">
                      <input
                        type="checkbox"
                        checked={themeDraft.schedule_enabled}
                        onChange={(event) => updateThemeDraft('schedule_enabled', event.target.checked)}
                      />
                      启用定时
                    </label>
                  </div>
                  <div className="schedule-mode-grid">
                    <label className="field">
                      <span>重复方式</span>
                      <select
                        value={themeDraft.schedule_mode || 'daily'}
                        onChange={(event) =>
                          updateThemeDraft('schedule_mode', event.target.value as ThemeScheduleMode)
                        }
                      >
                        <option value="daily">每天</option>
                        <option value="weekdays">指定星期</option>
                        <option value="interval">间隔天数</option>
                      </select>
                    </label>
                    {themeDraft.schedule_mode === 'interval' ? (
                      <>
                        <label className="field">
                          <span>间隔天数</span>
                          <input
                            type="number"
                            min={1}
                            max={365}
                            value={themeDraft.schedule_interval_days}
                            onChange={(event) =>
                              updateThemeDraft(
                                'schedule_interval_days',
                                Number.parseInt(event.target.value, 10) || 0,
                              )
                            }
                          />
                          <small>每隔 N 天执行一次，1-365 天。</small>
                        </label>
                        <label className="field">
                          <span>开始日期</span>
                          <input
                            type="date"
                            value={themeDraft.schedule_start_date}
                            onChange={(event) => updateThemeDraft('schedule_start_date', event.target.value)}
                          />
                          <small>从该日期起按间隔天数计算执行日。</small>
                        </label>
                      </>
                    ) : null}
                  </div>
                  {themeDraft.schedule_mode === 'weekdays' ? (
                    <div className="weekday-picker" role="group" aria-label="选择每周定时星期">
                      {themeWeekdayOptions.map((day) => {
                        const selected = (themeDraft.schedule_weekdays || []).includes(day.value)
                        return (
                          <label key={day.value} className={cx('weekday-chip', selected && 'is-active')}>
                            <input
                              type="checkbox"
                              checked={selected}
                              onChange={() => toggleThemeWeekday(day.value)}
                            />
                            <span>{day.label}</span>
                          </label>
                        )
                      })}
                    </div>
                  ) : null}
                  <small>
                    本地时间 HH:MM，多个时间用逗号分隔；可设为每天、每周指定几天（如周一、三、五）或每隔 N 天从开始日期执行。勾选“启用定时”后按此计划自动刷新。
                  </small>
                </div>
              </div>
              {themeDialogError ? (
                <p className="field-error" role="alert">
                  {themeDialogError}
                </p>
              ) : null}
              <div className="modal-actions">
                <button type="button" className="btn btn-outline" onClick={closeThemeDialog}>
                  取消
                </button>
                <button type="button" className="btn btn-primary" onClick={saveThemeDialog}>
                  {themeDialogMode === 'create' ? '添加主题' : '保存修改'}
                </button>
              </div>
            </div>
          </div>
        </div>
      ) : null}

      {dirPickerOpen ? (
        <DirectoryPicker
          title="选择音乐目录"
          onSelect={(path) => {
            update('musicPath', path)
            setDirPickerOpen(false)
          }}
          onClose={() => setDirPickerOpen(false)}
        />
      ) : null}

      {qrLoginOpen ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => setQrLoginOpen(false)}
        >
          <div
            className="modal-card settings-qr-modal"
            role="dialog"
            aria-modal="true"
            aria-labelledby="settings-qr-title"
            onClick={(event) => event.stopPropagation()}
          >
            <div className="settings-qr-head">
              <span className="settings-qr-icon" aria-hidden="true">
                <IconQrCode size={22} />
              </span>
              <div>
                <h3 id="settings-qr-title">米家 App 扫码登录</h3>
                <p>打开手机米家 App 扫一扫并确认登录，成功后会自动刷新小爱音箱列表。</p>
              </div>
            </div>
            <QRLoginPanel autoStart onAuthenticated={handleQRAuthenticated} />
            <div className="modal-actions">
              <button type="button" className="btn btn-outline" onClick={() => setQrLoginOpen(false)}>
                关闭
              </button>
            </div>
          </div>
        </div>
      ) : null}

      {themeDeleteTarget ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            closeDeleteThemeDialog()
          }}
        >
          <div
            className="modal-card"
            role="dialog"
            aria-modal="true"
            aria-labelledby="theme-delete-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="theme-delete-title">删除 AI 推荐主题？</h3>
            <p>
              确定删除 AI 推荐主题「{themeDeleteTarget.name || '未命名'}」吗？删除后需点击“保存更改”生效。
            </p>
            {themeDeleteFolderInfo ? (
              <label className="toggle-field theme-delete-option">
                <input
                  type="checkbox"
                  checked={themeDeleteFolder}
                  disabled={!themeDeleteFolderEligible}
                  onChange={(event) => setThemeDeleteFolder(event.target.checked)}
                />
                <span>
                  <strong>同时删除歌单「{themeDeleteFolderInfo.name}」</strong>
                  <small>
                    {themeDeleteFolderEligible
                      ? `该歌单当前有 ${themeDeleteFolderInfo.track_count} 首歌曲（${formatBytes(themeDeleteFolderInfo.total_size)}），删除后歌曲文件无法恢复。`
                      : '该主题使用多级目录，或歌单目录与其他主题共用，无法单独删除歌单。'}
                  </small>
                </span>
              </label>
            ) : (
              <p className="field-hint">该主题尚未生成对应的歌单目录，删除主题不会影响其它文件。</p>
            )}
            <p className="field-hint">
              {themeDeleteFolderInfo && themeDeleteFolderEligible
                ? '默认不删除歌单：保存后该歌单会降级为普通文件夹歌单，可继续在本地文件夹歌单中管理。'
                : '不删除歌单：保存后歌曲文件会保留（若仍被其它主题使用则继续作为 AI 推荐歌单，否则降级为普通文件夹歌单）。'}
            </p>
            <div className="modal-actions">
              <button type="button" className="btn btn-outline" onClick={closeDeleteThemeDialog}>
                取消
              </button>
              <button
                type="button"
                className={cx(
                  'btn',
                  themeDeleteFolder && themeDeleteFolderEligible ? 'btn-danger' : 'btn-primary',
                )}
                onClick={confirmDeleteTheme}
              >
                {themeDeleteFolder && themeDeleteFolderEligible ? '删除主题和歌单' : '删除主题'}
              </button>
            </div>
          </div>
        </div>
      ) : null}

      {folderDialogMode ? (
        <div
          className="modal-backdrop"
          role="presentation"
          onClick={() => {
            closeFolderDialog()
          }}
        >
          <div
            className="modal-card"
            role="dialog"
            aria-modal="true"
            aria-labelledby="folder-dialog-title"
            onClick={(event) => event.stopPropagation()}
          >
            <h3 id="folder-dialog-title">
              {folderDialogMode === 'create'
                ? '新增文件夹歌单'
                : folderDialogMode === 'rename'
                  ? '重命名文件夹歌单'
                  : '删除文件夹歌单'}
            </h3>
            {folderDialogMode === 'delete' && folderDialogTarget ? (
              <p>
                {folderDialogTarget.track_count > 0
                  ? `确定删除文件夹歌单「${folderDialogTarget.name}」吗？其中的 ${folderDialogTarget.track_count} 首歌曲文件（${formatBytes(folderDialogTarget.total_size)}）也会一并删除，此操作无法恢复。`
                  : `确定删除空的文件夹歌单「${folderDialogTarget.name}」吗？`}
              </p>
            ) : (
              <form
                className="download-form"
                onSubmit={(event) => {
                  event.preventDefault()
                  void submitFolderDialog()
                }}
              >
                <label className="field">
                  <span>{folderDialogMode === 'rename' ? '新的歌单名称' : '歌单名称'}</span>
                  <input
                    type="text"
                    value={folderNameInput}
                    onChange={(event) => setFolderNameInput(event.target.value)}
                    placeholder="例如：轻音乐"
                    disabled={folderBusy}
                    spellCheck={false}
                    autoFocus
                  />
                  <small>将在音乐目录下创建或使用同名一级子文件夹作为歌单。</small>
                </label>
              </form>
            )}
            {folderError ? (
              <p className="field-error" role="alert">
                {folderError}
              </p>
            ) : null}
            <div className="modal-actions">
              <button type="button" className="btn btn-outline" onClick={closeFolderDialog} disabled={folderBusy}>
                取消
              </button>
              <button
                type="button"
                className={cx('btn', folderDialogMode === 'delete' ? 'btn-danger' : 'btn-primary')}
                onClick={() => void submitFolderDialog()}
                disabled={folderBusy || (folderDialogMode !== 'delete' && !folderNameInput.trim())}
              >
                {folderBusy
                  ? '处理中…'
                  : folderDialogMode === 'delete'
                    ? '确认删除'
                    : folderDialogMode === 'rename'
                      ? '确认改名'
                      : '创建歌单'}
              </button>
            </div>
          </div>
        </div>
      ) : null}
    </div>
  )
}
