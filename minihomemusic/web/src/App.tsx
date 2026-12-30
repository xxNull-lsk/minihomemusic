import { lazy, Suspense, useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { api, ApiError, parseSSE } from './api'
import type {
  AuthStatus,
  DevicesPayload,
  LibraryEvent,
  OutputTarget,
  PlayMode,
  PlayerState,
  PluginInfo,
  Settings,
  SettingsEnvelope,
  SystemInfo,
  ToastMessage,
  Track,
  View,
} from './types'
import { Sidebar } from './components/Sidebar'
import { TopBar } from './components/TopBar'
import { LibraryView } from './components/LibraryView'
import { SearchView } from './components/SearchView'
import { QueueView } from './components/QueueView'
import { HelpView } from './components/HelpView'
import { LogsView, type LogsTab } from './components/LogsView'
import { VoiceGuideModal } from './components/VoiceHelp'
import type { SettingsCategoryId, ThemeActionRequest } from './components/SettingsView'
import { PlayerDock } from './components/PlayerDock'
import { Onboarding } from './components/Onboarding'
import { AuthScreen } from './components/AuthScreen'
import { IconClose, IconSpeaker } from './icons'
import { cx } from './utils'

const emptyPlayer: PlayerState = {
  target: 'browser',
  playing: false,
  track: null,
  queue: [],
  index: 0,
  mode: 'sequence',
  volume: 70,
  position: 0,
  duration: 0,
  play_token: 0,
  updated_at: '',
}

const emptyLibrary: LibraryEvent = {
  status: { scanning: false, tracks: 0, last_scan: '' },
  playlists: [],
}

const modeOrder: PlayMode[] = ['sequence', 'repeat_all', 'repeat_one', 'shuffle']
const VOICE_GUIDE_STORAGE_KEY = 'minihomemusic_voice_guide_seen'

const SettingsView = lazy(() =>
  import('./components/SettingsView').then((module) => ({ default: module.SettingsView })),
)

function App() {
  const [authStatus, setAuthStatus] = useState<AuthStatus | null>(null)
  const [authChecking, setAuthChecking] = useState(true)
  const [authError, setAuthError] = useState('')
  const [booting, setBooting] = useState(true)
  const [bootError, setBootError] = useState('')
  const [bound, setBound] = useState(false)
  const [bindingPromptSeen, setBindingPromptSeen] = useState(false)
  const [showOnboarding, setShowOnboarding] = useState(false)
  const [showVoiceGuide, setShowVoiceGuide] = useState(false)
  const [version, setVersion] = useState('')
  const [settings, setSettings] = useState<Settings | null>(null)
  const [system, setSystem] = useState<SystemInfo | null>(null)
  const [devices, setDevices] = useState<DevicesPayload>({ devices: [], selected_did: '' })
  const [plugins, setPlugins] = useState<PluginInfo[]>([])
  const [library, setLibrary] = useState<LibraryEvent>(emptyLibrary)
  const [favorites, setFavorites] = useState<Track[]>([])
  const [player, setPlayer] = useState<PlayerState>(emptyPlayer)
  const [view, setView] = useState<View>('library')
  const [logsTab, setLogsTab] = useState<LogsTab>('current')
  const [settingsCategory, setSettingsCategory] = useState<SettingsCategoryId>('account')
  const [settingsViewMounted, setSettingsViewMounted] = useState(false)
  const [themeActionRequest, setThemeActionRequest] = useState<ThemeActionRequest | null>(null)
  const [selectedPlaylist, setSelectedPlaylist] = useState('all')
  const [tracks, setTracks] = useState<Track[]>([])
  const [tracksLoading, setTracksLoading] = useState(false)
  const [tracksError, setTracksError] = useState('')
  const [libraryRevision, setLibraryRevision] = useState(0)
  const [realtimeConnected, setRealtimeConnected] = useState(true)
  const [toasts, setToasts] = useState<ToastMessage[]>([])
  const [localProgress, setLocalProgress] = useState(0)
  const [audioDuration, setAudioDuration] = useState(0)
  const [localVolume, setLocalVolume] = useState<number | null>(null)
  const [, setSpeakerTick] = useState(0)

  const authStatusRef = useRef<AuthStatus | null>(null)
  const authRecoveringRef = useRef(false)
  const audioRef = useRef<HTMLAudioElement>(null)
  const toastIdRef = useRef(0)
  const tracksReqRef = useRef(0)
  const selectedPlaylistRef = useRef(selectedPlaylist)
  const lastSyncRef = useRef(0)
  const lastAudioErrorKeyRef = useRef('')
  const volumeTimerRef = useRef<number | null>(null)
  const pendingVolumeRef = useRef<number | null>(null)
  const volumeSeqRef = useRef(0)
  const lastBlockedToastRef = useRef(0)
  const fadeRafRef = useRef(0)
  const fadeResolveRef = useRef<(() => void) | null>(null)
  const fadeActiveRef = useRef(false)
  const desiredVolumeRef = useRef(0.7)
  const fadeEnabledRef = useRef(true)

  selectedPlaylistRef.current = selectedPlaylist
  authStatusRef.current = authStatus
  desiredVolumeRef.current = Math.max(0, Math.min(1, (localVolume ?? player.volume) / 100))
  fadeEnabledRef.current = settings?.fade_enabled !== false
  const bootstrapped = settings !== null
  const isLAN = authStatus?.lan !== false
  const favoriteIds = useMemo(() => new Set(favorites.map((track) => track.id)), [favorites])

  useEffect(() => {
    if (view === 'settings') setSettingsViewMounted(true)
  }, [view])

  const showToast = useCallback((kind: ToastMessage['kind'], text: string) => {
    const id = ++toastIdRef.current
    setToasts((prev) => [...prev.slice(-3), { id, kind, text }])
    window.setTimeout(
      () => setToasts((prev) => prev.filter((toast) => toast.id !== id)),
      kind === 'error' ? 5200 : 3200,
    )
  }, [])

  const handleError = useCallback(
    (err: unknown, fallback: string) => {
      showToast('error', err instanceof Error && err.message ? err.message : fallback)
    },
    [showToast],
  )

  const cancelAudioFade = useCallback(() => {
    if (fadeRafRef.current) {
      cancelAnimationFrame(fadeRafRef.current)
      fadeRafRef.current = 0
    }
    fadeActiveRef.current = false
    const resolve = fadeResolveRef.current
    fadeResolveRef.current = null
    if (resolve) resolve()
  }, [])

  const rampAudioVolume = useCallback((audio: HTMLAudioElement, to: number, durationMs: number) => {
    if (fadeRafRef.current) {
      cancelAnimationFrame(fadeRafRef.current)
      fadeRafRef.current = 0
    }
    const previousResolve = fadeResolveRef.current
    fadeResolveRef.current = null
    if (previousResolve) previousResolve()

    const target = Math.max(0, Math.min(1, to))
    const from = Math.max(0, Math.min(1, audio.volume))
    if (durationMs <= 0) {
      audio.volume = target
      fadeActiveRef.current = false
      return Promise.resolve()
    }
    fadeActiveRef.current = true
    const start = performance.now()
    return new Promise<void>((resolve) => {
      let done = false
      const finish = () => {
        if (done) return
        done = true
        if (fadeResolveRef.current === finish) fadeResolveRef.current = null
        fadeRafRef.current = 0
        fadeActiveRef.current = false
        resolve()
      }
      fadeResolveRef.current = finish
      const step = (now: number) => {
        if (done) return
        const progress = Math.min(1, Math.max(0, (now - start) / durationMs))
        const eased =
          progress < 0.5 ? 2 * progress * progress : 1 - Math.pow(-2 * progress + 2, 2) / 2
        audio.volume = Math.max(0, Math.min(1, from + (target - from) * eased))
        if (progress >= 1) {
          audio.volume = target
          finish()
          return
        }
        fadeRafRef.current = requestAnimationFrame(step)
      }
      fadeRafRef.current = requestAnimationFrame(step)
    })
  }, [])

  const browserFadeOut = useCallback(async () => {
    const audio = audioRef.current
    if (!audio || !fadeEnabledRef.current) return false
    if (!audio.src || audio.paused || audio.volume <= 0.005) return false
    await rampAudioVolume(audio, 0, 220)
    return true
  }, [rampAudioVolume])

  const restoreBrowserVolume = useCallback(
    (faded: boolean) => {
      const audio = audioRef.current
      if (!audio) return
      const target = desiredVolumeRef.current
      if (faded && fadeEnabledRef.current) {
        void rampAudioVolume(audio, target, 240)
      } else {
        cancelAudioFade()
        audio.volume = target
      }
    },
    [cancelAudioFade, rampAudioVolume],
  )

  const clearAuthData = useCallback(() => {
    if (audioRef.current) audioRef.current.pause()
    if (volumeTimerRef.current) {
      window.clearTimeout(volumeTimerRef.current)
      volumeTimerRef.current = null
    }
    pendingVolumeRef.current = null
    cancelAudioFade()
    setAuthStatus(null)
    setBound(false)
    setBindingPromptSeen(false)
    setShowOnboarding(false)
    setShowVoiceGuide(false)
    setVersion('')
    setSettings(null)
    setSystem(null)
    setDevices({ devices: [], selected_did: '' })
    setPlugins([])
    setLibrary(emptyLibrary)
    setFavorites([])
    setPlayer(emptyPlayer)
    setTracks([])
    setTracksLoading(false)
    setTracksError('')
    setLocalProgress(0)
    setAudioDuration(0)
    setLocalVolume(null)
    setBootError('')
    setBooting(false)
    setSettingsCategory('account')
    setView('library')
    setSelectedPlaylist('all')
    setRealtimeConnected(true)
  }, [cancelAudioFade])

  const loadBootstrap = useCallback(async (statusOverride?: AuthStatus | null) => {
    setBooting(true)
    setBootError('')
    try {
      const data = await api.bootstrap()
      const lan = data.access?.lan ?? (statusOverride ?? authStatusRef.current)?.lan ?? true
      if (data.access && typeof data.access.lan === 'boolean') {
        const accessLan = data.access.lan
        setAuthStatus((prev) => (prev && prev.lan !== accessLan ? { ...prev, lan: accessLan } : prev))
      }
      setVersion(data.version)
      setBound(Boolean(data.bound))
      const promptSeen = Boolean(data.binding_prompt_seen)
      setBindingPromptSeen(promptSeen)
      setShowOnboarding(lan && !data.bound && !promptSeen)
      setSettings(data.settings)
      setSystem(data.system)
      setDevices(data.devices)
      setLibrary(data.library)
      setFavorites(data.favorites || [])
      setPlayer(data.player)
      if (!data.player.track) {
        setLocalProgress(0)
        setAudioDuration(0)
      }
    } catch (err) {
      if (err instanceof ApiError && err.status === 401) {
        return
      }
      setBootError(err instanceof Error ? err.message : '无法加载 MiniHomeMusic')
    } finally {
      setBooting(false)
    }
  }, [])

  const retryAuth = useCallback(async () => {
    setAuthChecking(true)
    setAuthError('')
    try {
      const status = await api.authStatus()
      setAuthStatus(status)
      setAuthChecking(false)
      if (status.configured && status.authenticated) {
        await loadBootstrap(status)
      }
    } catch (err) {
      setAuthChecking(false)
      setAuthError(err instanceof Error ? err.message : '无法连接 MiniHomeMusic')
    }
  }, [loadBootstrap])

  const handleAuthenticated = useCallback(
    (status: AuthStatus) => {
      setAuthStatus(status)
      setAuthChecking(false)
      setAuthError('')
      if (!status.configured || !status.authenticated) return
      void loadBootstrap(status)
    },
    [loadBootstrap],
  )

  const handleLogout = useCallback(async () => {
    try {
      await api.logout()
    } catch {
      // 即使请求失败也回到登录界面
    }
    authRecoveringRef.current = true
    setAuthChecking(true)
    setAuthError('')
    clearAuthData()
    try {
      const status = await api.authStatus()
      setAuthStatus(status)
    } catch (err) {
      setAuthStatus({
        configured: true,
        authenticated: false,
        username: '',
        lan: authStatusRef.current?.lan !== false,
        csrf_token: '',
      })
      setAuthError(err instanceof Error ? err.message : '无法连接 MiniHomeMusic')
    } finally {
      authRecoveringRef.current = false
      setAuthChecking(false)
    }
  }, [clearAuthData])

  useEffect(() => {
    let cancelled = false
    const init = async () => {
      setAuthChecking(true)
      setAuthError('')
      try {
        const status = await api.authStatus()
        if (cancelled) return
        setAuthStatus(status)
        setAuthChecking(false)
        if (status.configured && status.authenticated) {
          await loadBootstrap(status)
        }
      } catch (err) {
        if (cancelled) return
        setAuthChecking(false)
        setAuthError(err instanceof Error ? err.message : '无法连接 MiniHomeMusic')
      }
    }
    void init()
    return () => {
      cancelled = true
    }
  }, [loadBootstrap])

  useEffect(() => {
    const handleUnauthorized = () => {
      if (authRecoveringRef.current) return
      authRecoveringRef.current = true
      void (async () => {
        setAuthChecking(true)
        setAuthError('')
        clearAuthData()
        try {
          const status = await api.authStatus()
          setAuthStatus(status)
        } catch (err) {
          setAuthStatus({
            configured: true,
            authenticated: false,
            username: '',
            lan: true,
            csrf_token: '',
          })
          setAuthError(err instanceof Error ? err.message : '无法连接 MiniHomeMusic')
        } finally {
          authRecoveringRef.current = false
          setAuthChecking(false)
        }
      })()
    }
    window.addEventListener('mhm:unauthorized', handleUnauthorized)
    return () => window.removeEventListener('mhm:unauthorized', handleUnauthorized)
  }, [clearAuthData])

  const refreshPlugins = useCallback(async () => {
    try {
      const data = await api.listPlugins()
      setPlugins(data.plugins || [])
    } catch {
      // 插件列表加载失败不影响主界面使用
    }
  }, [])

  useEffect(() => {
    if (!bootstrapped) return
    void refreshPlugins()
  }, [bootstrapped, refreshPlugins])

  // Teach voice commands on the first visit after entering the main app.
  useEffect(() => {
    if (!bootstrapped || showOnboarding) return
    let seen = false
    try {
      seen = window.localStorage.getItem(VOICE_GUIDE_STORAGE_KEY) === '1'
    } catch {
      // localStorage unavailable: still show the guide on this load.
    }
    if (!seen) setShowVoiceGuide(true)
  }, [bootstrapped, showOnboarding])

  // Server-sent events keep player, library and device state in sync.
  useEffect(() => {
    if (!bootstrapped) return
    const source = new EventSource('/api/events?compact=1')
    source.onopen = () => setRealtimeConnected(true)
    source.onerror = () => setRealtimeConnected(false)

    const onPlayer = (event: Event) => {
      const data = parseSSE<PlayerState>(event as MessageEvent<string>)
      if (!data) return
      setPlayer((prev) =>
        'queue' in (data as unknown as Record<string, unknown>)
          ? data
          : { ...data, queue: prev.queue },
      )
    }
    const onDevices = (event: Event) => {
      const data = parseSSE<DevicesPayload>(event as MessageEvent<string>)
      if (!data) return
      setDevices(data)
      if (data.selected_did) {
        setSettings((prev) =>
          prev && prev.device_did !== data.selected_did
            ? { ...prev, device_did: data.selected_did }
            : prev,
        )
      }
    }
    const onLibrary = (event: Event) => {
      const data = parseSSE<LibraryEvent>(event as MessageEvent<string>)
      if (!data) return
      setLibrary(data)
      if (!data.status.scanning) {
        setLibraryRevision((value) => value + 1)
        if (!data.playlists.some((playlist) => playlist.id === selectedPlaylistRef.current)) {
          setSelectedPlaylist('all')
        }
        api
          .favorites()
          .then((result) => setFavorites(result.favorites || []))
          .catch(() => undefined)
      }
    }

    source.addEventListener('player', onPlayer)
    source.addEventListener('devices', onDevices)
    source.addEventListener('library', onLibrary)
    return () => {
      source.removeEventListener('player', onPlayer)
      source.removeEventListener('devices', onDevices)
      source.removeEventListener('library', onLibrary)
      source.close()
    }
  }, [bootstrapped])

  // Load tracks for the selected playlist after bootstrap and rescans.
  useEffect(() => {
    if (!bootstrapped) return
    const requestId = ++tracksReqRef.current
    setTracksLoading(true)
    setTracksError('')
    api
      .libraryTracks(selectedPlaylist)
      .then((response) => {
        if (requestId !== tracksReqRef.current) return
        setTracks(response.tracks || [])
      })
      .catch((err) => {
        if (requestId !== tracksReqRef.current) return
        setTracks([])
        setTracksError(err instanceof Error ? err.message : '加载歌曲失败')
      })
      .finally(() => {
        if (requestId === tracksReqRef.current) setTracksLoading(false)
      })
  }, [bootstrapped, selectedPlaylist, libraryRevision])

  // Audio source/token changes.
  const trackId = player.track?.id || ''
  const streamUrl = player.track?.stream_url || ''
  const playToken = player.play_token
  const target = player.target
  const playing = player.playing

  useEffect(() => {
    const audio = audioRef.current
    if (!audio) return
    if (!trackId || target !== 'browser') {
      cancelAudioFade()
      audio.pause()
      if (!trackId) {
        audio.removeAttribute('src')
        delete audio.dataset.playKey
        audio.load()
        setLocalProgress(0)
        setAudioDuration(0)
      }
      return
    }
    const key = `${trackId}|${playToken}|${streamUrl}`
    if (audio.dataset.playKey !== key) {
      audio.dataset.playKey = key
      cancelAudioFade()
      audio.src = streamUrl
      audio.load()
      setLocalProgress(0)
      setAudioDuration(player.track?.duration || 0)
      lastSyncRef.current = 0
      const targetVolume = desiredVolumeRef.current
      if (fadeEnabledRef.current && targetVolume > 0) {
        audio.volume = 0
        void rampAudioVolume(audio, targetVolume, 360)
      } else {
        audio.volume = targetVolume
      }
    }
  }, [trackId, playToken, streamUrl, target, cancelAudioFade, rampAudioVolume])

  // Play/pause reflected from server state.
  useEffect(() => {
    const audio = audioRef.current
    if (!audio) return
    if (!trackId || target !== 'browser') {
      audio.pause()
      return
    }
    if (!playing) {
      audio.pause()
      return
    }
    const promise = audio.play()
    if (promise) {
      promise.catch((err: DOMException) => {
        if (err.name === 'AbortError') return
        if (err.name === 'NotAllowedError') {
          const now = Date.now()
          if (now - lastBlockedToastRef.current > 2500) {
            lastBlockedToastRef.current = now
            showToast('info', '浏览器阻止了自动播放，请点击播放按钮')
          }
          return
        }
        const key = `${trackId}:${playToken}`
        if (lastAudioErrorKeyRef.current !== key) {
          lastAudioErrorKeyRef.current = key
          showToast('error', `无法播放《${player.track?.title || '当前歌曲'}》`)
        }
      })
    }
  }, [playing, target, trackId, playToken, showToast])

  // Keep audio volume in sync with the preview slider or server state.
  useEffect(() => {
    const audio = audioRef.current
    if (!audio) return
    const next = Math.max(0, Math.min(1, (localVolume ?? player.volume) / 100))
    desiredVolumeRef.current = next
    if (localVolume !== null) {
      cancelAudioFade()
      audio.volume = next
      return
    }
    if (fadeActiveRef.current) return
    audio.volume = next
  }, [localVolume, player.volume, cancelAudioFade])

  // Stop (or clear) resets progress to the beginning.
  useEffect(() => {
    if (!trackId || target !== 'browser') return
    if (!playing && player.position === 0) {
      const audio = audioRef.current
      if (audio && audio.currentTime > 0.05) {
        try {
          audio.currentTime = 0
        } catch {
          // Ignore reset errors when metadata is not ready.
        }
      }
      setLocalProgress(0)
    }
  }, [playing, player.position, target, trackId])

  // Advance the displayed progress while a speaker is playing.
  useEffect(() => {
    if (player.target !== 'speaker' || !player.playing) return
    const timer = window.setInterval(() => setSpeakerTick((value) => value + 1), 500)
    return () => window.clearInterval(timer)
  }, [player.target, player.playing, player.play_token])

  useEffect(() => {
    return () => {
      if (volumeTimerRef.current) window.clearTimeout(volumeTimerRef.current)
      cancelAudioFade()
    }
  }, [cancelAudioFade])

  const playQueue = useCallback(
    async (queue: Track[], index: number, presetPlayer?: PlayerState) => {
      if (queue.length === 0) return
      const base = presetPlayer ?? player
      const safeIndex = Math.max(0, Math.min(index, queue.length - 1))
      let nextTarget: OutputTarget = base.target
      let did = devices.selected_did || base.device_did || devices.devices[0]?.did || ''
      if (!isLAN || !bound) {
        nextTarget = 'browser'
        did = ''
      } else if (nextTarget === 'speaker' && !did) {
        nextTarget = 'browser'
        showToast('info', '还没有连接小爱音箱，已切换到本机播放')
      }
      const faded = await browserFadeOut()
      try {
        const state = await api.play({
          track: queue[safeIndex],
          queue,
          index: safeIndex,
          target: nextTarget,
          device_did: did || undefined,
        })
        setPlayer(state)
      } catch (err) {
        restoreBrowserVolume(faded)
        handleError(err, '播放失败')
      }
    },
    [player, devices, showToast, handleError, browserFadeOut, restoreBrowserVolume, isLAN, bound],
  )

  const handlePlayPause = useCallback(async () => {
    try {
      if (player.track) {
        if (player.playing) {
          setPlayer(await api.pause())
        } else {
          const audio = audioRef.current
          const displayDuration = audioDuration || player.duration || player.track.duration || 0
          if (audio && displayDuration > 0 && localProgress >= displayDuration - 0.4) {
            audio.currentTime = 0
            setLocalProgress(0)
          }
          setPlayer(await api.resume())
        }
      } else if (tracks.length > 0) {
        await playQueue(tracks, 0)
      } else {
        showToast('info', '先从曲库或在线搜歌里选一首歌吧')
      }
    } catch (err) {
      handleError(err, '播放控制失败')
    }
  }, [player, tracks, audioDuration, localProgress, playQueue, handleError, showToast])

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.code !== 'Space' || event.repeat) return
      if (event.metaKey || event.ctrlKey || event.altKey) return
      const element = event.target as HTMLElement | null
      if (!element) return
      const tag = element.tagName
      if (tag === 'INPUT' || tag === 'TEXTAREA' || tag === 'SELECT' || tag === 'BUTTON' || element.isContentEditable) {
        return
      }
      event.preventDefault()
      void handlePlayPause()
    }
    window.addEventListener('keydown', onKeyDown)
    return () => window.removeEventListener('keydown', onKeyDown)
  }, [handlePlayPause])

  const handleNavigate = (nextView: View) => {
    setView(nextView)
  }

  const openSettingsCategory = (category: SettingsCategoryId = 'account') => {
    setSettingsCategory(category)
    setThemeActionRequest(null)
    setView('settings')
    window.requestAnimationFrame(() => {
      document.querySelector('.main-scroll')?.scrollTo({ top: 0 })
    })
  }

  const openLogs = (tab: LogsTab = 'current') => {
    setLogsTab(tab)
    setView('logs')
    window.requestAnimationFrame(() => {
      document.querySelector('.main-scroll')?.scrollTo({ top: 0 })
    })
  }

  const openSettingsThemeAction = (type: 'create' | 'delete', themeId?: string) => {
    setSettingsCategory('ai')
    setThemeActionRequest({ type, themeId, nonce: Date.now() })
    setView('settings')
    window.requestAnimationFrame(() => {
      document.querySelector('.main-scroll')?.scrollTo({ top: 0 })
    })
  }

  const dismissVoiceGuide = (openHelp = false) => {
    try {
      window.localStorage.setItem(VOICE_GUIDE_STORAGE_KEY, '1')
    } catch {
      // Ignore storage failures.
    }
    setShowVoiceGuide(false)
    if (openHelp) setView('help')
  }

  const handleSelectPlaylist = (id: string) => {
    setView('library')
    if (id !== selectedPlaylist) {
      setSelectedPlaylist(id)
      setTracks([])
    }
  }

  const handlePlayAll = useCallback(
    async (shuffle: boolean) => {
      if (tracks.length === 0) return
      const playlistPlayMode = settings?.playlist_play_mode === 'repeat_all' ? 'repeat_all' : 'shuffle'
      const desiredMode: PlayMode = shuffle ? 'shuffle' : playlistPlayMode
      let base = player
      if (player.mode !== desiredMode) {
        try {
          base = await api.setMode(desiredMode)
          setPlayer(base)
        } catch (err) {
          handleError(err, '切换播放模式失败')
          return
        }
      }
      const randomStart = shuffle || settings?.playlist_start_mode !== 'first'
      const index = randomStart ? Math.floor(Math.random() * tracks.length) : 0
      await playQueue(tracks, index, base)
    },
    [tracks, player, playQueue, handleError, settings],
  )

  const handleNext = useCallback(async () => {
    const faded = await browserFadeOut()
    try {
      setPlayer(await api.next(false))
    } catch (err) {
      restoreBrowserVolume(faded)
      handleError(err, '切歌失败')
    }
  }, [browserFadeOut, restoreBrowserVolume, handleError])

  const handlePrev = useCallback(async () => {
    const faded = await browserFadeOut()
    try {
      setPlayer(await api.prev())
    } catch (err) {
      restoreBrowserVolume(faded)
      handleError(err, '切歌失败')
    }
  }, [browserFadeOut, restoreBrowserVolume, handleError])

  const handleStop = useCallback(async () => {
    const audio = audioRef.current
    const faded = await browserFadeOut()
    if (faded && audio) audio.pause()
    try {
      setPlayer(await api.stop())
      if (faded && audio) {
        cancelAudioFade()
        audio.volume = desiredVolumeRef.current
      }
    } catch (err) {
      if (faded && audio) void audio.play().catch(() => undefined)
      restoreBrowserVolume(faded)
      handleError(err, '停止播放失败')
    }
  }, [browserFadeOut, restoreBrowserVolume, cancelAudioFade, handleError])

  const handleModeCycle = useCallback(async () => {
    const currentIndex = modeOrder.indexOf(player.mode)
    const nextMode = modeOrder[(currentIndex + 1) % modeOrder.length]
    try {
      setPlayer(await api.setMode(nextMode))
    } catch (err) {
      handleError(err, '切换播放模式失败')
    }
  }, [player.mode, handleError])

  const handleVolumeChange = (value: number) => {
    const clamped = Math.max(0, Math.min(100, Math.round(value)))
    setLocalVolume(clamped)
    pendingVolumeRef.current = clamped
    const seq = ++volumeSeqRef.current
    if (volumeTimerRef.current) window.clearTimeout(volumeTimerRef.current)
    volumeTimerRef.current = window.setTimeout(() => {
      const pending = pendingVolumeRef.current
      if (pending === null) return
      pendingVolumeRef.current = null
      api
        .setVolume(pending)
        .then((state) => {
          if (seq === volumeSeqRef.current) {
            setPlayer(state)
            setLocalVolume(null)
          }
        })
        .catch((err) => {
          if (seq === volumeSeqRef.current) {
            setLocalVolume(null)
            handleError(err, '设置音量失败')
          }
        })
    }, 220)
  }

  const handleSeek = async (value: number) => {
    if (!player.track) return
    if (player.target === 'speaker') {
      showToast('info', '小爱音箱不支持拖动进度')
      return
    }
    const audio = audioRef.current
    const clamped = Math.max(0, Math.min(value, player.duration || value))
    if (audio && Number.isFinite(clamped)) {
      try {
        audio.currentTime = clamped
      } catch {
        // Ignore seek errors before metadata is ready.
      }
    }
    setLocalProgress(clamped)
    lastSyncRef.current = Date.now()
    try {
      setPlayer(await api.seek(clamped))
    } catch (err) {
      handleError(err, '调整进度失败')
    }
  }

  const handleTargetChange = async (nextTarget: OutputTarget, deviceDid?: string) => {
    if (nextTarget === 'speaker' && !bound) {
      if (isLAN) {
        setShowOnboarding(true)
      } else {
        showToast('info', '小爱音箱仅支持局域网控制')
      }
      return
    }
    if (!isLAN && nextTarget === 'speaker') {
      showToast('info', '小爱音箱仅支持局域网控制')
      return
    }
    const did = deviceDid || devices.selected_did || player.device_did || devices.devices[0]?.did || ''
    if (nextTarget === player.target && (nextTarget === 'browser' || did === (player.device_did || ''))) {
      return
    }
    if (nextTarget === 'speaker' && !did) {
      if (!bound) {
        setShowOnboarding(true)
        return
      }
      showToast('info', '还没有可用的小爱音箱，请先在系统设置中刷新设备')
      setView('settings')
      return
    }
    try {
      const state = await api.setTarget(nextTarget, did)
      setPlayer(state)
      if (nextTarget === 'speaker') {
        const device = devices.devices.find((item) => item.did === did)
        showToast('success', `已切换到${device ? `「${device.name}」` : '小爱音箱'}`)
      }
    } catch (err) {
      handleError(err, '切换输出设备失败')
    }
  }

  const handleToggleFavorite = useCallback(
    async (track: Track) => {
      const wasFavorite = favoriteIds.has(track.id)
      try {
        const response = await api.toggleFavorite(track, !wasFavorite)
        setFavorites(response.favorites || [])
        showToast('success', wasFavorite ? '已取消收藏' : '已加入收藏')
      } catch (err) {
        handleError(err, '收藏操作失败')
      }
    },
    [favoriteIds, showToast, handleError],
  )

  const handleRefreshLibrary = useCallback(async () => {
    if (library.status.scanning) return
    setLibrary((prev) => ({ ...prev, status: { ...prev.status, scanning: true } }))
    try {
      await api.refreshLibrary()
    } catch (err) {
      setLibrary((prev) => ({ ...prev, status: { ...prev.status, scanning: false } }))
      handleError(err, '刷新曲库失败')
    }
  }, [library.status.scanning, handleError])

  const handleRemoveFromQueue = async (index: number) => {
    try {
      setPlayer(await api.removeFromQueue(index))
    } catch (err) {
      handleError(err, '移除歌曲失败')
    }
  }

  const handleClearQueue = async () => {
    const faded = await browserFadeOut()
    try {
      setPlayer(await api.clearQueue())
      showToast('success', '播放队列已清空')
    } catch (err) {
      restoreBrowserVolume(faded)
      handleError(err, '清空队列失败')
    }
  }

  const handleSettingsSaved = (envelope: SettingsEnvelope) => {
    setSettings(envelope.settings)
    setSystem(envelope.system)
    if (typeof envelope.bound === 'boolean') {
      setBound(envelope.bound)
      if (envelope.bound) {
        setBindingPromptSeen(true)
        setShowOnboarding(false)
      }
    }
  }

  const reloadSettings = useCallback(async () => {
    try {
      const envelope = await api.settings()
      setSettings(envelope.settings)
      setSystem(envelope.system)
      if (typeof envelope.bound === 'boolean') setBound(envelope.bound)
    } catch {
      // 保留当前界面状态，后台刷新设置失败时不打断操作
    }
  }, [])

  const handleOnboardingComplete = (envelope: SettingsEnvelope, payload: DevicesPayload) => {
    const nextSettings = { ...envelope.settings }
    if (payload.selected_did) nextSettings.device_did = payload.selected_did
    setSettings(nextSettings)
    setSystem(envelope.system)
    setDevices(payload)
    setBound(true)
    setBindingPromptSeen(true)
    setShowOnboarding(false)
    setView('library')
    void api.dismissBindingPrompt().catch(() => undefined)

    if (payload.devices.length > 0) {
      showToast('success', `小米账号已绑定，发现 ${payload.devices.length} 台小爱音箱`)
    } else {
      showToast('success', '小米账号已绑定')
    }
  }

  const handleOnboardingSkip = (envelope?: SettingsEnvelope | null, sessionBound = false) => {
    if (envelope) {
      setSettings(envelope.settings)
      setSystem(envelope.system)
    }
    if (sessionBound || envelope?.bound) {
      setBound(true)
      setBindingPromptSeen(true)
    } else if (envelope && typeof envelope.bound === 'boolean') {
      setBound(false)
    }
    setBindingPromptSeen(true)
    setShowOnboarding(false)
    setView('library')
  }

  const handleDevicesRefreshed = (payload: DevicesPayload) => {
    setDevices(payload)
    setBound(true)
    setBindingPromptSeen(true)
    if (payload.selected_did) {
      setSettings((prev) =>
        prev && prev.device_did !== payload.selected_did
          ? { ...prev, device_did: payload.selected_did }
          : prev,
      )
    }
  }

  const handleReloadTracks = () => setLibraryRevision((value) => value + 1)

  if (authChecking) {
    return (
      <div className="boot-screen">
        <div className="boot-mark" aria-hidden="true">
          <span className="brand-disc" />
          <span className="brand-needle" />
        </div>
        <h1>MiniHomeMusic</h1>
        <p>正在确认登录状态…</p>
        <div className="boot-line" aria-hidden="true" />
      </div>
    )
  }

  if (!authStatus) {
    return (
      <div className="boot-screen is-error">
        <div className="boot-mark" aria-hidden="true">
          <span className="brand-disc" />
          <span className="brand-needle" />
        </div>
        <h1>打不开 MiniHomeMusic</h1>
        <p>{authError || '请确认服务正在运行'}</p>
        <button type="button" className="btn btn-primary" onClick={() => void retryAuth()}>
          重新连接
        </button>
      </div>
    )
  }

  if (!authStatus.configured || !authStatus.authenticated) {
    return <AuthScreen status={authStatus} onAuthenticated={handleAuthenticated} />
  }

  if (booting && !settings) {
    return (
      <div className="boot-screen">
        <div className="boot-mark" aria-hidden="true">
          <span className="brand-disc" />
          <span className="brand-needle" />
        </div>
        <h1>MiniHomeMusic</h1>
        <p>正在打开唱片架…</p>
        <div className="boot-line" aria-hidden="true" />
      </div>
    )
  }

  if (!settings || !system) {
    return (
      <div className="boot-screen is-error">
        <div className="boot-mark" aria-hidden="true">
          <span className="brand-disc" />
          <span className="brand-needle" />
        </div>
        <h1>打不开 MiniHomeMusic</h1>
        <p>{bootError || '请确认服务正在运行'}</p>
        <button type="button" className="btn btn-primary" onClick={() => void loadBootstrap()}>
          重新连接
        </button>
      </div>
    )
  }

  if (showOnboarding && isLAN) {
    return (
      <Onboarding
        settings={settings}
        system={system}
        onComplete={handleOnboardingComplete}
        onSkip={handleOnboardingSkip}
      />
    )
  }

  const currentPlaylist = library.playlists.find((playlist) => playlist.id === selectedPlaylist)
  const displayDuration =
    player.target === 'browser'
      ? audioDuration || player.duration || player.track?.duration || 0
      : player.duration || player.track?.duration || 0

  let displayProgress = localProgress
  if (player.target === 'speaker') {
    displayProgress = player.position
    if (player.playing && player.updated_at) {
      const updated = new Date(player.updated_at).getTime()
      if (Number.isFinite(updated)) {
        displayProgress += Math.max(0, (Date.now() - updated) / 1000)
      }
    }
    if (displayDuration > 0) displayProgress = Math.min(displayProgress, displayDuration)
  }

  return (
    <div className="shell">
      <Sidebar
        view={view}
        playlists={library.playlists}
        themes={settings.ai_recommend_themes}
        selectedPlaylist={selectedPlaylist}
        status={library.status}
        version={version}
        onNavigate={handleNavigate}
        onSelectPlaylist={handleSelectPlaylist}
        onRefreshLibrary={() => void handleRefreshLibrary()}
        onManagePlaylists={() => openSettingsCategory('library')}
        onManageAIThemes={() => openSettingsCategory('ai')}
      />

      <main className="main">
        <TopBar
          view={view}
          player={player}
          devices={devices}
          realtimeConnected={realtimeConnected}
          accountBound={bound}
          lan={isLAN}
          onTargetChange={(nextTarget, did) => void handleTargetChange(nextTarget, did)}
          onOpenSettings={() => {
            if (!bound && isLAN) {
              setShowOnboarding(true)
            } else {
              openSettingsCategory(isLAN ? 'account' : 'security')
            }
          }}
        />
        <div className="main-scroll">
          {!bound && isLAN && !bindingPromptSeen && view !== 'settings' ? (
            <div className="account-banner" role="region" aria-label="绑定小米账号提示">
              <span className="account-banner-icon" aria-hidden="true">
                <IconSpeaker size={20} />
              </span>
              <span className="account-banner-copy">
                <strong>还没有绑定小米账号</strong>
                <span>绑定后即可发现小爱音箱，把本地和在线音乐推送到音箱播放。</span>
              </span>
              <button
                type="button"
                className="btn btn-primary"
                onClick={() => setShowOnboarding(true)}
              >
                绑定小米账号
              </button>
            </div>
          ) : null}
          <section hidden={view !== 'library'}>
            <LibraryView
              playlist={currentPlaylist}
              playlists={library.playlists}
              recommendThemes={settings.ai_recommend_themes}
              tracks={tracks}
              loading={tracksLoading}
              error={tracksError}
              scanning={library.status.scanning}
              scanError={library.status.error}
              musicPath={system.music_path}
              player={player}
              favoriteIds={favoriteIds}
              onPlayQueue={(queue, index) => void playQueue(queue, index)}
              onPlayAll={(shuffle) => void handlePlayAll(shuffle)}
              onToggleFavorite={(track) => void handleToggleFavorite(track)}
              onRefreshLibrary={() => void handleRefreshLibrary()}
              onReload={handleReloadTracks}
              onSelectPlaylist={handleSelectPlaylist}
              onOpenSettings={() => openSettingsCategory('library')}
              onManagePlaylists={() => openSettingsCategory('library')}
              onManageAIThemes={() => openSettingsCategory('ai')}
              onCreateAITheme={() => openSettingsThemeAction('create')}
              onDeleteAITheme={(themeId) => openSettingsThemeAction('delete', themeId)}
              onSettingsReload={reloadSettings}
              onToast={showToast}
            />
          </section>
          <section hidden={view !== 'search'}>
            <SearchView
              player={player}
              favoriteIds={favoriteIds}
              plugins={plugins}
              onPlayResults={(queue, index) => void playQueue(queue, index)}
              onToggleFavorite={(track) => void handleToggleFavorite(track)}
              onToast={showToast}
            />
          </section>
          <section hidden={view !== 'queue'}>
            <QueueView
              player={player}
              favoriteIds={favoriteIds}
              onPlayAt={(index) => void playQueue(player.queue, index)}
              onRemove={(index) => void handleRemoveFromQueue(index)}
              onClear={() => void handleClearQueue()}
              onToggleFavorite={(track) => void handleToggleFavorite(track)}
              onGoLibrary={() => setView('library')}
              onGoSearch={() => setView('search')}
            />
          </section>
          <section hidden={view !== 'help'}>
            <HelpView
              settings={settings}
              onGoLibrary={() => setView('library')}
              onOpenVoiceSettings={() => openSettingsCategory('account')}
            />
          </section>
          <section hidden={view !== 'logs'}>
            <LogsView
              settings={settings}
              tab={logsTab}
              onTabChange={setLogsTab}
              onSettingsSaved={handleSettingsSaved}
              onToast={showToast}
            />
          </section>
          <section hidden={view !== 'settings'}>
            {settingsViewMounted ? (
              <Suspense
                fallback={
                  <div className="empty-state is-compact">
                    <p>正在加载设置…</p>
                  </div>
                }
              >
                <SettingsView
                  settings={settings}
                  system={system}
                  devices={devices}
                  library={library}
                  plugins={plugins}
                  auth={authStatus}
                  category={settingsCategory}
                  onCategoryChange={setSettingsCategory}
                  themeActionRequest={themeActionRequest}
                  onThemeActionHandled={() => setThemeActionRequest(null)}
                  onSettingsSaved={handleSettingsSaved}
                  onDevicesRefreshed={handleDevicesRefreshed}
                  onPluginsRefresh={refreshPlugins}
                  onRefreshLibrary={() => void handleRefreshLibrary()}
                  onLogout={() => void handleLogout()}
                  onAuthUpdated={setAuthStatus}
                  onSettingsReload={reloadSettings}
                  onOpenLogs={openLogs}
                  onToast={showToast}
                />
              </Suspense>
            ) : null}
          </section>
        </div>
      </main>

      <PlayerDock
        player={player}
        favoriteIds={favoriteIds}
        progress={displayProgress}
        duration={displayDuration}
        volume={localVolume ?? player.volume}
        onTogglePlay={() => void handlePlayPause()}
        onPrev={() => void handlePrev()}
        onNext={() => void handleNext()}
        onStop={() => void handleStop()}
        onModeCycle={() => void handleModeCycle()}
        onSeek={(value) => void handleSeek(value)}
        onVolumeChange={handleVolumeChange}
        onToggleFavorite={(track) => void handleToggleFavorite(track)}
        onOpenQueue={() => setView('queue')}
      />

      <audio
        ref={audioRef}
        preload="metadata"
        onTimeUpdate={(event) => {
          const audio = event.currentTarget
          setLocalProgress(audio.currentTime)
          const now = Date.now()
          if (player.target === 'browser' && now - lastSyncRef.current > 5000) {
            lastSyncRef.current = now
            void api.syncPosition(audio.currentTime)
          }
        }}
        onLoadedMetadata={(event) => {
          const audio = event.currentTarget
          if (Number.isFinite(audio.duration) && audio.duration > 0) {
            setAudioDuration(audio.duration)
          }
          if (!player.playing && player.position > 0) {
            const max = Number.isFinite(audio.duration) && audio.duration > 0 ? audio.duration : player.position
            const position = Math.min(player.position, max)
            try {
              audio.currentTime = position
              setLocalProgress(position)
            } catch {
              // Ignore seek failures on incomplete media.
            }
          }
        }}
        onDurationChange={(event) => {
          const { duration } = event.currentTarget
          if (Number.isFinite(duration) && duration > 0) setAudioDuration(duration)
        }}
        onEnded={() => {
          api
            .next(true)
            .then((state) => setPlayer(state))
            .catch((err) => handleError(err, '自动切歌失败'))
        }}
        onError={(event) => {
          const audio = event.currentTarget
          if (player.target !== 'browser' || !player.track) return
          if (audio.error?.code === 1) return
          const key = `${player.track.id}:${player.play_token}`
          if (lastAudioErrorKeyRef.current === key) return
          lastAudioErrorKeyRef.current = key
          showToast('error', `无法播放《${player.track.title || '当前歌曲'}》，音源不可用或格式不受支持`)
          api
            .pause()
            .then((state) => setPlayer(state))
            .catch(() => undefined)
        }}
      />

      {showVoiceGuide ? (
        <VoiceGuideModal
          themes={settings.ai_recommend_themes}
          onDismiss={() => dismissVoiceGuide(false)}
          onOpenHelp={() => dismissVoiceGuide(true)}
        />
      ) : null}

      <div className="toast-stack" aria-live="polite">
        {toasts.map((toast) => (
          <div key={toast.id} className={cx('toast', `toast-${toast.kind}`)} role={toast.kind === 'error' ? 'alert' : 'status'}>
            <span className="toast-dot" />
            <span className="toast-text">{toast.text}</span>
            <button
              type="button"
              className="toast-close"
              aria-label="关闭提示"
              onClick={() => setToasts((prev) => prev.filter((item) => item.id !== toast.id))}
            >
              <IconClose size={14} />
            </button>
          </div>
        ))}
      </div>
    </div>
  )
}

export default App
