import { useState, type FormEvent } from 'react'
import { api } from '../api'
import type {
  DevicesPayload,
  Settings,
  SettingsEnvelope,
  SettingsPatch,
  SystemInfo,
} from '../types'
import {
  IconCheck,
  IconFolder,
  IconLibrary,
  IconRefresh,
  IconSearch,
  IconSpeaker,
} from '../icons'
import { cx } from '../utils'
import { QRLoginPanel } from './QRLogin'
import { DirectoryPicker } from './DirectoryPicker'

interface OnboardingProps {
  settings: Settings
  system: SystemInfo
  onComplete: (envelope: SettingsEnvelope, payload: DevicesPayload) => void
  onSkip: (envelope?: SettingsEnvelope | null, sessionBound?: boolean) => void
}

type LoginMode = 'password' | 'qr' | 'cookie'
type Step = 'form' | 'result'

function errorText(err: unknown, fallback: string): string {
  return err instanceof Error && err.message ? err.message : fallback
}

export function Onboarding({ settings, system, onComplete, onSkip }: OnboardingProps) {
  const [step, setStep] = useState<Step>('form')
  const [mode, setMode] = useState<LoginMode>('qr')
  const [account, setAccount] = useState(settings.account || '')
  const [password, setPassword] = useState('')
  const [cookie, setCookie] = useState('')
  const [showPassword, setShowPassword] = useState(false)
  const [busy, setBusy] = useState(false)
  const [busyLabel, setBusyLabel] = useState('正在绑定…')
  const [error, setError] = useState('')
  const [savedEnvelope, setSavedEnvelope] = useState<SettingsEnvelope | null>(null)
  const [result, setResult] = useState<DevicesPayload>({ devices: [], selected_did: '' })

  const [qrWorking, setQrWorking] = useState(false)
  const [musicPath, setMusicPath] = useState(settings.music_path || './music')
  const [dirPickerOpen, setDirPickerOpen] = useState(false)
  const [logBusy, setLogBusy] = useState(false)
  const [logError, setLogError] = useState('')

  const downloadDiagnosticLog = async () => {
    if (logBusy) return
    setLogBusy(true)
    setLogError('')
    try {
      const link = await api.rawLogLink('download')
      const anchor = document.createElement('a')
      anchor.href = link.url
      anchor.download = 'minihomemusic.log'
      anchor.style.display = 'none'
      document.body.appendChild(anchor)
      anchor.click()
      anchor.remove()
    } catch (err) {
      setLogError(errorText(err, '生成诊断日志链接失败'))
    } finally {
      setLogBusy(false)
    }
  }

  const needsVerify = /验证|风控|验证码|扫码/.test(error)
  const resolvedMusicPath = musicPath.trim() || './music'

  const changeMode = (next: LoginMode) => {
    if (busy || qrWorking) return
    setMode(next)
    setError('')
  }

  const handleSubmit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (busy) return
    setError('')

    const trimmedAccount = account.trim()
    const trimmedCookie = cookie.trim()
    if (mode === 'password') {
      if (!trimmedAccount) {
        setError('请填写小米账号（手机号、邮箱或小米 ID）')
        return
      }
      if (!password) {
        setError('请填写小米账号密码')
        return
      }
    } else if (mode === 'cookie') {
      if (!trimmedCookie) {
        setError('请粘贴登录 Cookie')
        return
      }
    } else {
      return
    }

    const patch: SettingsPatch =
      mode === 'password'
        ? { account: trimmedAccount, password, music_path: resolvedMusicPath }
        : { cookie: trimmedCookie, music_path: resolvedMusicPath }

    setBusy(true)
    setBusyLabel('正在登录小米账号…')
    setError('')
    let envelope: SettingsEnvelope
    try {
      envelope = await api.updateSettings(patch)
    } catch (err) {
      setError(errorText(err, '保存账号信息失败'))
      setBusy(false)
      return
    }
    setSavedEnvelope(envelope)

    setBusyLabel('正在查找小爱音箱…')
    try {
      const payload = await api.refreshDevices()
      setResult(payload)
      setSavedEnvelope({ ...envelope, bound: true })
      setStep('result')
    } catch (err) {
      setError(`账号信息已保存，但登录或查找设备失败：${errorText(err, '请稍后重试')}`)
    } finally {
      setBusy(false)
    }
  }

  const finishQRAuth = async () => {
    const envelope = await api.updateSettings({ music_path: resolvedMusicPath })
    const payload = await api.refreshDevices()
    setResult(payload)
    setSavedEnvelope({ ...envelope, bound: true })
    setStep('result')
  }

  const handleSkip = async () => {
    if (busy || qrWorking) return
    setBusy(true)
    setBusyLabel('正在保存本地曲库位置…')
    setError('')
    try {
      const envelope = await api.updateSettings({ music_path: resolvedMusicPath })
      try {
        await api.dismissBindingPrompt()
      } catch {
        // 即使记录引导状态失败也先进入主界面，下次登录仍可重新提示。
      }
      setSavedEnvelope(envelope)
      onSkip(envelope)
    } catch (err) {
      setError(errorText(err, '保存本地曲库位置失败'))
      setBusy(false)
    }
  }

  const retryDevices = async () => {
    if (busy) return
    setBusy(true)
    setBusyLabel('正在重新查找小爱音箱…')
    setError('')
    try {
      const payload = await api.refreshDevices()
      setResult(payload)
    } catch (err) {
      setError(errorText(err, '查找设备失败，请稍后重试'))
    } finally {
      setBusy(false)
    }
  }

  const enterApp = () => {
    if (!savedEnvelope) return
    onComplete(savedEnvelope, result)
  }

  return (
    <div className="onboarding">
      <section className="onboarding-brand">
        <div className="brand onboarding-top-brand">
          <div className="brand-mark" aria-hidden="true">
            <span className="brand-disc" />
            <span className="brand-needle" />
          </div>
          <div className="brand-text">
            <div className="brand-name">MiniHomeMusic</div>
            <div className="brand-sub">小家音乐台</div>
          </div>
        </div>

        <div className="onboarding-hero">
          <p className="onboarding-kicker">先认识一下你的小爱音箱</p>
          <h1>
            把小米账号接进来，
            <br />
            让小爱唱起来
          </h1>
          <p>
            绑定小米账号后，MiniHomeMusic 会发现你家的小爱音箱，把本地曲库和在线搜到的歌，直接推送到音箱播放。
          </p>
          <ul className="onboarding-points">
            <li>
              <span className="onboarding-point-icon">
                <IconSpeaker size={18} />
              </span>
              <div>
                <strong>自动发现小爱音箱</strong>
                <span>无需手动填写设备 ID，登录后自动获取设备列表。</span>
              </div>
            </li>
            <li>
              <span className="onboarding-point-icon">
                <IconLibrary size={18} />
              </span>
              <div>
                <strong>本地曲库 + 在线搜歌</strong>
                <span>一个队列播放所有音乐，在浏览器和小爱音箱之间自由切换。</span>
              </div>
            </li>
            <li>
              <span className="onboarding-point-icon">
                <IconSearch size={18} />
              </span>
              <div>
                <strong>账号只留在这台设备</strong>
                <span>账号信息仅保存在本机配置文件，除登录小米外不会提供给第三方。</span>
              </div>
            </li>
          </ul>
        </div>

        <div className="onboarding-brand-foot">
          <IconCheck size={14} />
          稍后也可以从页面横幅或右上角「输出」重新绑定
        </div>
        <div className="onboarding-art" aria-hidden="true" />
      </section>

      <section className="onboarding-panel" aria-live="polite">
        {step === 'form' ? (
          <div className="onboarding-card">
            <div className="onboarding-card-head">
              <span className="onboarding-step">首次使用 · 绑定账号</span>
              <h2>
                {mode === 'qr'
                  ? '米家 App 扫码登录（推荐）'
                  : mode === 'password'
                    ? '绑定小米账号'
                    : '用 Cookie 登录'}
              </h2>
              <p>
                {mode === 'qr'
                  ? '推荐首次使用直接打开米家 App 扫码并确认登录，无需输入密码，也能避免新设备安全验证。'
                  : mode === 'password'
                    ? '输入小米账号和密码，MiniHomeMusic 会在本机登录并查找你账号下的小爱音箱。'
                    : '粘贴浏览器登录小米账号后获得的 Cookie，适合账号登录遇到安全验证时使用。'}
              </p>
            </div>

            <div className="onboarding-tabs" role="tablist" aria-label="登录方式">
              <button
                type="button"
                role="tab"
                aria-selected={mode === 'qr'}
                className={cx('onboarding-tab', mode === 'qr' && 'is-active')}
                onClick={() => changeMode('qr')}
                disabled={busy || qrWorking}
              >
                米家扫码
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={mode === 'password'}
                className={cx('onboarding-tab', mode === 'password' && 'is-active')}
                onClick={() => changeMode('password')}
                disabled={busy || qrWorking}
              >
                账号密码
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={mode === 'cookie'}
                className={cx('onboarding-tab', mode === 'cookie' && 'is-active')}
                onClick={() => changeMode('cookie')}
                disabled={busy || qrWorking}
              >
                Cookie 登录
              </button>
            </div>

            {mode === 'qr' ? (
              <QRLoginPanel autoStart onAuthenticated={finishQRAuth} onBusyChange={setQrWorking} />
            ) : (
              <form className="onboarding-form" onSubmit={(event) => void handleSubmit(event)} noValidate>
                {mode === 'password' ? (
                  <>
                    <label className="field">
                      <span>小米账号</span>
                      <input
                        type="text"
                        value={account}
                        onChange={(event) => setAccount(event.target.value)}
                        placeholder="手机号、邮箱或小米 ID"
                        autoComplete="username"
                        spellCheck={false}
                        autoFocus
                        disabled={busy}
                      />
                    </label>
                    <label className="field">
                      <span>密码</span>
                      <div className="password-field">
                        <input
                          type={showPassword ? 'text' : 'password'}
                          value={password}
                          onChange={(event) => setPassword(event.target.value)}
                          placeholder="输入小米账号密码"
                          autoComplete="current-password"
                          disabled={busy}
                        />
                        <button
                          type="button"
                          className="password-toggle"
                          onClick={() => setShowPassword((value) => !value)}
                          aria-label={showPassword ? '隐藏密码' : '显示密码'}
                          disabled={busy}
                        >
                          {showPassword ? '隐藏' : '显示'}
                        </button>
                      </div>
                    </label>
                  </>
                ) : (
                  <label className="field">
                    <span>登录 Cookie</span>
                    <textarea
                      rows={4}
                      value={cookie}
                      onChange={(event) => setCookie(event.target.value)}
                      placeholder="userId=...; passToken=... 或 userId=...; serviceToken=..."
                      spellCheck={false}
                      disabled={busy}
                    />
                    <small>从已登录的小米账号页面复制 Cookie，需包含 userId 以及 passToken 或 serviceToken。</small>
                  </label>
                )}
                <button
                  type="submit"
                  className="btn btn-primary onboarding-submit"
                  disabled={busy}
                  aria-busy={busy}
                >
                  {busy ? (
                    <>
                      <IconRefresh size={17} className="spin" />
                      {busyLabel}
                    </>
                  ) : (
                    '绑定并查找音箱'
                  )}
                </button>
              </form>
            )}

            {error ? (
              <div className="onboarding-error" role="alert">
                <div>{error}</div>
                {needsVerify && mode !== 'qr' ? (
                  <div className="onboarding-verify-actions">
                    <button
                      type="button"
                      className="text-link inline-link"
                      onClick={() => changeMode('qr')}
                    >
                      用米家 App 扫码登录（推荐）
                    </button>
                    <span aria-hidden="true">·</span>
                    <button
                      type="button"
                      className="text-link inline-link"
                      onClick={() => changeMode('cookie')}
                    >
                      改用 Cookie 登录
                    </button>
                  </div>
                ) : null}
                <div className="onboarding-error-tools">
                  <button
                    type="button"
                    className="text-link inline-link"
                    onClick={() => void downloadDiagnosticLog()}
                    disabled={logBusy}
                  >
                    {logBusy ? '生成日志链接中…' : '下载诊断日志'}
                  </button>
                  {logError ? <span className="field-error">{logError}</span> : null}
                </div>
              </div>
            ) : null}

            <div className="onboarding-music-path">
              <div className="onboarding-music-head">
                <strong>本地曲库位置</strong>
                <span>默认 ./music，也可以从根目录选择一个文件夹</span>
              </div>
              <div className="path-input-row">
                <input
                  type="text"
                  value={musicPath}
                  onChange={(event) => setMusicPath(event.target.value)}
                  placeholder="./music"
                  spellCheck={false}
                  disabled={busy}
                  aria-label="本地曲库位置"
                />
                <button
                  type="button"
                  className="btn btn-outline"
                  onClick={() => setDirPickerOpen(true)}
                  disabled={busy}
                >
                  <IconFolder size={15} />
                  选择目录
                </button>
              </div>
              <small>可以直接填写路径，也可以打开目录选择对话框从根目录开始选择；目录会校验读写权限。</small>
            </div>

            <button
              type="button"
              className="onboarding-skip"
              onClick={() => void handleSkip()}
              disabled={busy || qrWorking}
            >
              暂不绑定，先进入小家音乐台
            </button>
            <p className="onboarding-skip-hint">不绑定也能播放本地曲库与在线歌曲，只是暂时不能推送到小爱音箱。</p>

            <div className="onboarding-card-foot">
              <IconCheck size={14} />
              <span>
                账号仅保存在本机 <code>{system.config_path}</code>，权限 600。
                <button
                  type="button"
                  className="text-link inline-link foot-log-link"
                  onClick={() => void downloadDiagnosticLog()}
                  disabled={logBusy}
                >
                  {logBusy ? '生成日志链接中…' : '下载日志'}
                </button>
                {logError ? <span className="field-error">{logError}</span> : null}
              </span>
            </div>
          </div>
        ) : (
          <div className="onboarding-card onboarding-result">
            <div className="onboarding-success-icon" aria-hidden="true">
              <IconCheck size={28} />
            </div>
            <span className="onboarding-step">{result.devices.length > 0 ? '绑定成功' : '账号已连接'}</span>
            <h2>{result.devices.length > 0 ? '小米账号已绑定' : '没有发现小爱音箱'}</h2>
            <p className="onboarding-result-copy">
              {result.devices.length > 0
                ? `已经找到 ${result.devices.length} 台小爱音箱。进入 MiniHomeMusic 后，可在右上角「输出」里切换到音箱播放。`
                : '账号已经连接，但这个账号下暂时没有可用的小爱音箱。你仍然可以使用本地曲库与在线搜歌，通过本机浏览器播放。'}
            </p>

            {result.devices.length > 0 ? (
              <div className="bound-device-list">
                {result.devices.map((device, index) => (
                  <div className="bound-device" key={device.did}>
                    <span className="bound-device-icon">
                      <IconSpeaker size={18} />
                    </span>
                    <span className="bound-device-copy">
                      <strong>{device.name}</strong>
                      <small>
                        {device.hardware || device.did}
                        {index === 0 ? ' · 默认音箱' : ''}
                      </small>
                    </span>
                    {index === 0 ? <IconCheck size={17} /> : null}
                  </div>
                ))}
              </div>
            ) : null}

            {error ? (
              <div className="onboarding-error" role="alert">
                {error}
              </div>
            ) : null}

            <div className="onboarding-result-actions">
              {result.devices.length > 0 ? (
                <>
                  <button type="button" className="btn btn-primary onboarding-submit" onClick={enterApp}>
                    进入 MiniHomeMusic
                  </button>
                  <button type="button" className="btn btn-ghost" onClick={() => void retryDevices()} disabled={busy}>
                    <IconRefresh size={16} className={busy ? 'spin' : undefined} />
                    {busy ? '正在查找…' : '重新查找设备'}
                  </button>
                </>
              ) : (
                <>
                  <button
                    type="button"
                    className="btn btn-primary onboarding-submit"
                    onClick={() => void retryDevices()}
                    disabled={busy}
                  >
                    <IconRefresh size={16} className={busy ? 'spin' : undefined} />
                    {busy ? '正在查找…' : '重新查找设备'}
                  </button>
                  <button type="button" className="btn btn-outline" onClick={enterApp} disabled={busy}>
                    先进入 MiniHomeMusic（仅本机播放）
                  </button>
                </>
              )}
            </div>

            <div className="onboarding-card-foot">
              <IconCheck size={14} />
              之后可在「系统设置 → 智能音箱」中刷新设备或切换默认音箱。
            </div>
          </div>
        )}
      </section>

      {dirPickerOpen ? (
        <DirectoryPicker
          title="选择本地曲库目录"
          onSelect={(path) => {
            setMusicPath(path)
            setDirPickerOpen(false)
          }}
          onClose={() => setDirPickerOpen(false)}
        />
      ) : null}
    </div>
  )
}
