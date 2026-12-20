import { useEffect, useRef, useState } from 'react'
import { api } from '../api'
import type { QRStartResponse } from '../types'
import { IconRefresh } from '../icons'
import { cx } from '../utils'

function errorText(err: unknown, fallback: string): string {
  return err instanceof Error && err.message ? err.message : fallback
}

interface QRLoginPanelProps {
  autoStart?: boolean
  onAuthenticated: () => Promise<void> | void
  onBusyChange?: (busy: boolean) => void
}

export function QRLoginPanel({ autoStart = true, onAuthenticated, onBusyChange }: QRLoginPanelProps) {
  const [qr, setQr] = useState<QRStartResponse | null>(null)
  const [message, setMessage] = useState('')
  const [starting, setStarting] = useState(false)
  const [busy, setBusy] = useState(false)
  const [expired, setExpired] = useState(false)
  const [imageFailed, setImageFailed] = useState(false)
  const [authed, setAuthed] = useState(false)
  const [error, setError] = useState('')
  const onAuthenticatedRef = useRef(onAuthenticated)
  const onBusyChangeRef = useRef(onBusyChange)
  onAuthenticatedRef.current = onAuthenticated
  onBusyChangeRef.current = onBusyChange
  const mountedRef = useRef(true)
  const initialStartedRef = useRef(false)

  useEffect(() => {
    mountedRef.current = true
    return () => {
      mountedRef.current = false
    }
  }, [])

  const working = starting || busy

  useEffect(() => {
    onBusyChangeRef.current?.(working)
  }, [working])

  const startQR = async () => {
    if (starting || busy) return
    setStarting(true)
    setQr(null)
    setImageFailed(false)
    setExpired(false)
    setAuthed(false)
    setError('')
    setMessage('正在生成米家登录二维码…')
    try {
      const next = await api.qrStart()
      if (!mountedRef.current) return
      setQr(next)
      setMessage('请打开米家 App，扫一扫并在手机上确认登录')
    } catch (err) {
      if (!mountedRef.current) return
      setMessage('')
      setError(errorText(err, '生成米家登录二维码失败'))
    } finally {
      if (mountedRef.current) setStarting(false)
    }
  }

  useEffect(() => {
    if (!autoStart || initialStartedRef.current) return
    initialStartedRef.current = true
    void startQR()
    // 只在组件挂载时自动生成一次二维码，失败后由用户手动刷新。
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const finishQRAuth = async () => {
    setBusy(true)
    setError('')
    setMessage('扫码成功，正在读取小爱音箱…')
    try {
      await onAuthenticatedRef.current()
    } catch (err) {
      if (!mountedRef.current) return
      setError(`扫码成功，但读取小爱音箱失败：${errorText(err, '请重试')}`)
      setMessage('登录已完成，可点击“重试查找设备”')
    } finally {
      if (mountedRef.current) setBusy(false)
    }
  }

  useEffect(() => {
    if (!qr || authed) return
    let cancelled = false
    let timer: number | null = null

    const poll = async () => {
      try {
        const status = await api.qrStatus(qr.id)
        if (cancelled) return
        if (status.status === 'pending') {
          setMessage(status.message || '等待米家 App 扫码确认…')
          timer = window.setTimeout(() => void poll(), 2000)
        } else if (status.status === 'authenticated') {
          setAuthed(true)
          await finishQRAuth()
        } else if (status.status === 'expired') {
          setExpired(true)
          setMessage(status.message || '二维码已过期，请刷新后重新扫码')
        } else {
          setError(status.message || '扫码登录失败，请刷新二维码重试')
          setMessage('')
        }
      } catch (err) {
        if (cancelled) return
        setExpired(true)
        setMessage('')
        setError(errorText(err, '查询扫码状态失败，请刷新二维码重试'))
      }
    }

    timer = window.setTimeout(() => void poll(), 900)
    return () => {
      cancelled = true
      if (timer !== null) window.clearTimeout(timer)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [qr?.id, authed])

  return (
    <div className="qr-login">
      <div className="qr-frame">
        {qr && !imageFailed ? (
          <img
            key={qr.id}
            src={qr.qr_url}
            alt="米家 App 登录二维码"
            className="qr-image"
            referrerPolicy="no-referrer"
            onError={() => setImageFailed(true)}
          />
        ) : (
          <div className="qr-placeholder" aria-live="polite">
            {working ? (
              <>
                <IconRefresh size={26} className="spin" />
                <span>正在生成二维码…</span>
              </>
            ) : (
              <span>二维码暂不可用，请点击刷新</span>
            )}
          </div>
        )}
      </div>
      {message ? <p className={cx('qr-message', expired && 'is-warning')}>{message}</p> : null}
      {imageFailed && qr ? (
        <p className="qr-message is-warning">二维码图片加载失败，请刷新或检查网络。</p>
      ) : null}
      {error ? (
        <p className="qr-message is-warning" role="alert">
          {error}
        </p>
      ) : null}
      <div className="qr-actions">
        <button
          type="button"
          className="btn btn-outline"
          onClick={() => void startQR()}
          disabled={working || authed}
        >
          <IconRefresh size={15} className={starting ? 'spin' : undefined} />
          {starting ? '生成中…' : '刷新二维码'}
        </button>
        {authed ? (
          <button
            type="button"
            className="btn btn-primary"
            onClick={() => void finishQRAuth()}
            disabled={working}
          >
            {busy ? '读取设备中…' : '重试查找设备'}
          </button>
        ) : null}
      </div>
      <p className="qr-hint">
        打开手机上的米家 App，点击右上角「扫一扫」，扫描后在手机上确认登录。二维码约{' '}
        {qr?.expires_in || 120} 秒后过期，过期后请刷新。
      </p>
    </div>
  )
}
