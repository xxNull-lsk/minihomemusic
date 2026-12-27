import { useEffect, useState, type FormEvent } from 'react'
import { api } from '../api'
import type { AuthStatus } from '../types'
import {
  IconCheck,
  IconHeadphones,
  IconLibrary,
  IconRefresh,
  IconSpeaker,
} from '../icons'

interface AuthScreenProps {
  status: AuthStatus
  onAuthenticated: (status: AuthStatus) => void
}

const LAST_USERNAME_STORAGE_KEY = 'minihomemusic_last_username'

function errorText(err: unknown, fallback: string): string {
  return err instanceof Error && err.message ? err.message : fallback
}

function rememberedUsername(): string {
  try {
    return window.localStorage.getItem(LAST_USERNAME_STORAGE_KEY) || ''
  } catch {
    return ''
  }
}

function rememberUsername(username: string): void {
  try {
    window.localStorage.setItem(LAST_USERNAME_STORAGE_KEY, username)
  } catch {
    // Ignore storage failures.
  }
}

export function AuthScreen({ status, onAuthenticated }: AuthScreenProps) {
  const configured = status.configured
  const lan = status.lan !== false
  const [username, setUsername] = useState(() => (configured ? rememberedUsername() : 'admin'))
  const [password, setPassword] = useState('')
  const [confirmPassword, setConfirmPassword] = useState('')
  const [showPassword, setShowPassword] = useState(false)
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState('')

  useEffect(() => {
    setError('')
    setPassword('')
    setConfirmPassword('')
    if (!configured) {
      setUsername('admin')
    }
  }, [configured])

  const handleSubmit = async (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    if (busy) return
    setError('')

    const trimmedUsername = username.trim()
    if (!trimmedUsername) {
      setError('请填写用户名')
      return
    }

    if (!configured) {
      if (!lan) return
      if (trimmedUsername.length < 2 || trimmedUsername.length > 32) {
        setError('用户名长度需为 2-32 个字符')
        return
      }
      if (password.length < 8) {
        setError('密码至少需要 8 个字符')
        return
      }
      if (password !== confirmPassword) {
        setError('两次输入的密码不一致')
        return
      }
      setBusy(true)
      try {
        const result = await api.setup(trimmedUsername, password)
        rememberUsername(trimmedUsername)
        onAuthenticated(result)
      } catch (err) {
        setError(errorText(err, '初始化管理员账号失败'))
        setBusy(false)
      }
      return
    }

    if (!password) {
      setError('请填写密码')
      return
    }
    setBusy(true)
    try {
      const result = await api.login(trimmedUsername, password)
      rememberUsername(trimmedUsername)
      onAuthenticated(result)
    } catch (err) {
      setError(errorText(err, '登录失败'))
      setBusy(false)
    }
  }

  const clearError = () => {
    if (error) setError('')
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
          <p className="onboarding-kicker">{configured ? '欢迎回来' : '首次使用 · 初始化管理员'}</p>
          <h1>
            {configured ? (
              <>
                登录小家音乐台，
                <br />
                把音乐放出来
              </>
            ) : (
              <>
                先给音乐台
                <br />
                设一道门
              </>
            )}
          </h1>
          <p>
            {configured
              ? '请输入管理员账号和密码进入 MiniHomeMusic。局域网内可连接小爱音箱播放，公网访问仅支持本机播放。'
              : 'MiniHomeMusic 已将控制端保护起来。首次使用请创建一个管理员账号，之后每次访问都需要先登录。'}
          </p>
          <ul className="onboarding-points">
            <li>
              <span className="onboarding-point-icon">
                <IconSpeaker size={18} />
              </span>
              <div>
                <strong>局域网控制音箱</strong>
                <span>在家庭局域网内登录后，可继续发现小爱音箱并推送音乐。</span>
              </div>
            </li>
            <li>
              <span className="onboarding-point-icon">
                <IconHeadphones size={18} />
              </span>
              <div>
                <strong>公网也能本机播放</strong>
                <span>远程访问时仅开放浏览器播放，不会暴露音箱控制能力。</span>
              </div>
            </li>
            <li>
              <span className="onboarding-point-icon">
                <IconLibrary size={18} />
              </span>
              <div>
                <strong>账号信息只保存在本机</strong>
                <span>管理员账号信息只保存在这台设备上，密码会安全保存。</span>
              </div>
            </li>
          </ul>
        </div>

        <div className="onboarding-brand-foot">
          <IconCheck size={14} />
          {configured ? '登录后可在系统设置中管理账号与登录设备' : '初始化完成后即可进入小家音乐台'}
        </div>
        <div className="onboarding-art" aria-hidden="true" />
      </section>

      <section className="onboarding-panel" aria-live="polite">
        <div className="onboarding-card">
          <div className="onboarding-card-head">
            <span className="onboarding-step">{configured ? '管理员登录' : '首次初始化 · 创建管理员'}</span>
            <h2>{configured ? '登录 MiniHomeMusic' : '创建管理员账号'}</h2>
            <p>
              {configured
                ? '请输入管理员用户名和密码。连续多次输错可能会被暂时限制登录。'
                : '该账号用于登录 MiniHomeMusic 管理界面，用户名 2-32 个字符，密码至少 8 个字符。'}
            </p>
          </div>

          {!configured && !lan ? (
            <div className="onboarding-error" style={{ marginTop: 16 }} role="alert">
              首次初始化账号只能在局域网内完成，请先在本机或家庭局域网打开页面
            </div>
          ) : null}

          <form
            className="onboarding-form"
            style={{ marginTop: !configured && !lan ? 14 : 20 }}
            onSubmit={(event) => void handleSubmit(event)}
            noValidate
          >
            <label className="field">
              <span>用户名</span>
              <input
                type="text"
                value={username}
                onChange={(event) => {
                  setUsername(event.target.value)
                  clearError()
                }}
                placeholder={configured ? '输入管理员用户名' : '2-32 个字符，默认 admin'}
                autoComplete="username"
                autoCapitalize="none"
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
                  onChange={(event) => {
                    setPassword(event.target.value)
                    clearError()
                  }}
                  placeholder={configured ? '输入密码' : '至少 8 个字符'}
                  autoComplete={configured ? 'current-password' : 'new-password'}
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

            {!configured ? (
              <label className="field">
                <span>确认密码</span>
                <input
                  type={showPassword ? 'text' : 'password'}
                  value={confirmPassword}
                  onChange={(event) => {
                    setConfirmPassword(event.target.value)
                    clearError()
                  }}
                  placeholder="再次输入密码"
                  autoComplete="new-password"
                  disabled={busy}
                />
              </label>
            ) : null}

            {error ? (
              <div className="onboarding-error" role="alert">
                {error}
              </div>
            ) : null}

            <button
              type="submit"
              className="btn btn-primary onboarding-submit"
              disabled={busy || (!configured && !lan)}
              aria-busy={busy}
            >
              {busy ? (
                <>
                  <IconRefresh size={17} className="spin" />
                  {configured ? '正在登录…' : '正在初始化…'}
                </>
              ) : configured ? (
                '登录'
              ) : (
                '创建管理员并进入'
              )}
            </button>
          </form>

          <div className="onboarding-card-foot">
            <IconCheck size={14} />
            {configured
              ? '管理员账号信息只保存在这台设备上，请妥善保管。'
              : '公网访问需先在家庭局域网内完成初始化。'}
          </div>
        </div>
      </section>
    </div>
  )
}
