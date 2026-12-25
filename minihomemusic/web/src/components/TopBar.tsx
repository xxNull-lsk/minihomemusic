import { useEffect, useRef, useState } from 'react'
import type { Device, DevicesPayload, OutputTarget, PlayerState, View } from '../types'
import {
  IconCheck,
  IconChevron,
  IconHeadphones,
  IconSettings,
  IconSpeaker,
} from '../icons'
import { cx } from '../utils'

interface TopBarProps {
  view: View
  player: PlayerState
  devices: DevicesPayload
  realtimeConnected: boolean
  accountBound: boolean
  lan: boolean
  onTargetChange: (target: OutputTarget, deviceDid?: string) => void
  onOpenSettings: () => void
}

const viewMeta: Record<View, { title: string; subtitle: string }> = {
  library: { title: '音乐库', subtitle: '本地唱片架与歌单' },
  search: { title: '在线搜歌', subtitle: '搜索网络曲库，随点随播' },
  queue: { title: '播放队列', subtitle: '接下来要听的歌' },
  help: { title: '语音帮助', subtitle: '小爱语音指令速查与使用说明' },
  logs: { title: '系统日志', subtitle: '登录、播放、语音、设置与插件操作记录' },
  settings: { title: '系统设置', subtitle: '账号、音箱、曲库与网络' },
}

function activeDevice(player: PlayerState, devices: DevicesPayload): Device | undefined {
  return (
    devices.devices.find((d) => d.did === player.device_did) ||
    devices.devices.find((d) => d.did === devices.selected_did) ||
    devices.devices[0]
  )
}

export function TopBar({
  view,
  player,
  devices,
  realtimeConnected,
  accountBound,
  lan,
  onTargetChange,
  onOpenSettings,
}: TopBarProps) {
  const [open, setOpen] = useState(false)
  const menuRef = useRef<HTMLDivElement>(null)
  const meta = viewMeta[view]
  const currentDevice = activeDevice(player, devices)
  const effectiveTarget: OutputTarget = lan && accountBound && player.target === 'speaker' ? 'speaker' : 'browser'

  useEffect(() => {
    if (!open) return
    const handlePointer = (event: MouseEvent) => {
      if (menuRef.current && !menuRef.current.contains(event.target as Node)) {
        setOpen(false)
      }
    }
    const handleKey = (event: KeyboardEvent) => {
      if (event.key === 'Escape') setOpen(false)
    }
    document.addEventListener('mousedown', handlePointer)
    document.addEventListener('keydown', handleKey)
    return () => {
      document.removeEventListener('mousedown', handlePointer)
      document.removeEventListener('keydown', handleKey)
    }
  }, [open])

  const select = (target: OutputTarget, did?: string) => {
    setOpen(false)
    onTargetChange(target, did)
  }

  const summary =
    effectiveTarget === 'speaker'
      ? currentDevice?.name || '小爱音箱'
      : '本机播放'

  return (
    <header className="topbar">
      <div className="topbar-title">
        <h2>{meta.title}</h2>
        <p>{meta.subtitle}</p>
      </div>
      <div className="topbar-actions">
        {!realtimeConnected ? (
          <span className="realtime-pill is-offline" title="实时连接已断开，正在重连">
            <span className="status-dot" />
            重连中
          </span>
        ) : null}
        <div className="output-menu" ref={menuRef}>
          <button
            type="button"
            className={cx('output-trigger', effectiveTarget === 'speaker' && 'is-speaker')}
            onClick={() => setOpen((value) => !value)}
            aria-haspopup="menu"
            aria-expanded={open}
          >
            <span className="output-icon">
              {effectiveTarget === 'speaker' ? <IconSpeaker size={18} /> : <IconHeadphones size={18} />}
            </span>
            <span className="output-copy">
              <span className="output-label">输出</span>
              <span className="output-value">{summary}</span>
            </span>
            <IconChevron size={16} />
          </button>
          {open ? (
            <div className="output-popover" role="menu">
              <button
                type="button"
                role="menuitemradio"
                aria-checked={effectiveTarget === 'browser'}
                className={cx('output-option', effectiveTarget === 'browser' && 'is-active')}
                onClick={() => select('browser')}
              >
                <span className="option-icon">
                  <IconHeadphones size={18} />
                </span>
                <span className="option-text">
                  <strong>本机浏览器</strong>
                  <small>使用当前设备扬声器播放</small>
                </span>
                {effectiveTarget === 'browser' ? <IconCheck size={17} /> : null}
              </button>
              {lan ? (
                <>
                  <div className="output-divider">小爱音箱</div>
                  {devices.devices.length === 0 ? (
                    <div className="output-empty">
                      <p>还没有发现小爱音箱</p>
                      {devices.error ? <p className="output-error">{devices.error}</p> : null}
                      <button
                        type="button"
                        className="text-link"
                        onClick={() => {
                          setOpen(false)
                          onOpenSettings()
                        }}
                      >
                        <IconSettings size={15} />
                        {accountBound ? '查看账号与设备设置' : '去绑定小米账号'}
                      </button>
                    </div>
                  ) : (
                    devices.devices.map((device) => {
                      const checked =
                        player.target === 'speaker' &&
                        (player.device_did === device.did ||
                          (!player.device_did && currentDevice?.did === device.did))
                      return (
                        <button
                          key={device.did}
                          type="button"
                          role="menuitemradio"
                          aria-checked={checked}
                          className={cx('output-option', checked && 'is-active')}
                          onClick={() => select('speaker', device.did)}
                        >
                          <span className="option-icon">
                            <IconSpeaker size={18} />
                          </span>
                          <span className="option-text">
                            <strong>{device.name}</strong>
                            <small>{device.hardware || device.did}</small>
                          </span>
                          {checked ? <IconCheck size={17} /> : null}
                        </button>
                      )
                    })
                  )}
                </>
              ) : (
                <div className="output-empty">
                  <p>公网访问仅支持本机播放</p>
                </div>
              )}
            </div>
          ) : null}
        </div>
      </div>
    </header>
  )
}
