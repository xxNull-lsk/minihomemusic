import type { AIRecommendTheme } from '../types'
import { IconSpeaker } from '../icons'

interface VoiceHelpItem {
  command: string
  description: string
}

interface VoiceHelpGroup {
  id: string
  title: string
  description?: string
  items: VoiceHelpItem[]
}

const voiceHelpGroups: VoiceHelpGroup[] = [
  {
    id: 'play',
    title: '播放歌曲与歌单',
    description: '支持自然口语说法，会优先使用本地曲库，找不到时按规则回退到歌单或在线搜索下载。',
    items: [
      {
        command: '播放歌曲 <歌名> / 播放音乐 <歌名>',
        description:
          '播放指定歌曲；也可以说“播放本地歌曲 <歌名>”或“播放本地音乐 <歌名>”。如果不指定歌名（例如只说“播放歌曲”“播放音乐”或“播放”），会随机播放全部歌曲。',
      },
      {
        command: '播放 <歌名或歌单名>',
        description:
          '优先播放本地匹配歌曲；没有匹配歌曲时尝试同名本地歌单；仍然找不到时会在线搜索歌曲，下载到“自动下载”目录并播放。',
      },
      {
        command: '播放 <歌手或歌单名> 的歌',
        description:
          '优先按名称匹配本地歌单；没有匹配歌单时播放本地该歌手的歌曲；本地也没有时在线搜索并播放。',
      },
      {
        command: '播放本地歌单 <歌单名> / 播放歌单 <歌单名> / 播放列表 <歌单名>',
        description: '播放指定本地歌单，例如“播放本地歌单 纯音乐”“播放歌单 收藏”。',
      },
    ],
  },
  {
    id: 'control',
    title: '播放控制',
    items: [
      {
        command: '下一首 / 下一曲 / 切歌 / 换一首',
        description: '播放队列中的下一首歌曲。',
      },
      {
        command: '上一首 / 上一曲 / 上一首歌',
        description: '播放队列中的上一首歌曲。',
      },
      {
        command: '暂停 / 暂停播放 / 暂停音乐',
        description: '暂停当前歌曲。',
      },
      {
        command: '继续 / 继续播放 / 恢复播放',
        description: '继续播放已暂停的歌曲。',
      },
      {
        command: '停止 / 停止播放 / 停 / 关闭 / 关掉音乐 / 关机',
        description: '停止当前播放，并同步停止小爱音箱正在播放的音频。',
      },
    ],
  },
  {
    id: 'mode',
    title: '播放模式',
    items: [
      {
        command: '随机播放 / 单曲循环 / 全部循环 / 列表循环 / 顺序播放',
        description: '切换当前歌单的播放模式。',
      },
    ],
  },
  {
    id: 'favorite',
    title: '收藏',
    items: [
      {
        command: '加入收藏 / 收藏这首歌 / 喜欢这首歌',
        description: '将当前正在播放的歌曲加入“我的收藏”。',
      },
      {
        command: '取消收藏 / 取消喜欢',
        description: '将当前正在播放的歌曲移出“我的收藏”。',
      },
    ],
  },
  {
    id: 'recommend',
    title: '智能推荐',
    items: [
      {
        command: '刷新智能推荐歌单 / 刷新智能推荐 / 刷新推荐歌单',
        description: '立即刷新全部 AI 推荐主题并下载新歌。',
      },
    ],
  },
  {
    id: 'tips',
    title: '使用提示',
    items: [
      {
        command: '唤醒词与语气',
        description:
          '可以直接对小爱说口令，也可以在前面加上“小爱同学”“请”“帮我”等词，句尾常见标点和“吧 / 啊 / 呀”等语气词会被自动忽略。',
      },
      {
        command: '需要填写本机地址',
        description:
          '语音播放需要小爱音箱能访问本机地址，请在“系统设置 → 播放与访问地址”中填写这台设备在局域网中的地址。',
      },
      {
        command: '语音开关与日志',
        description:
          '可在“系统设置 → 智能音箱”中启用或关闭语音口令；每次语音识别、匹配与播放结果都会记录在诊断日志中。',
      },
    ],
  },
]

export function VoiceHelpContent({
  themes,
  compact = false,
}: {
  themes: AIRecommendTheme[]
  compact?: boolean
}) {
  return (
    <div className={compact ? 'voice-help-content is-compact' : 'voice-help-content'}>
      {voiceHelpGroups.map((group) => (
        <section className="voice-help-group" key={group.id}>
          <div className="voice-help-group-head">
            <h3>{group.title}</h3>
            {group.description ? <p>{group.description}</p> : null}
          </div>
          <ul className="voice-command-list">
            {group.items.map((item) => (
              <li key={item.command}>
                <code>{item.command}</code>
                <span>{item.description}</span>
              </li>
            ))}
          </ul>
        </section>
      ))}
      {themes.length > 0 ? (
        <section className="voice-help-group">
          <div className="voice-help-group-head">
            <h3>AI 推荐主题语音命令</h3>
            <p>每个 AI 推荐主题都有独立的唤醒命令，说对应命令即可只刷新该主题。</p>
          </div>
          <ul className="voice-command-list">
            {themes.map((theme) => (
              <li key={theme.id}>
                <code>{theme.voice_command || `刷新本地${theme.name}`}</code>
                <span>
                  刷新 AI 推荐主题「{theme.name}」
                  {theme.schedule_enabled ? '（已启用定时刷新）' : ''}
                </span>
              </li>
            ))}
          </ul>
        </section>
      ) : null}
    </div>
  )
}

export function VoiceGuideModal({
  themes,
  onDismiss,
  onOpenHelp,
}: {
  themes: AIRecommendTheme[]
  onDismiss: () => void
  onOpenHelp: () => void
}) {
  return (
    <div className="modal-backdrop voice-guide-backdrop" role="presentation">
      <div
        className="modal-card voice-guide-modal"
        role="dialog"
        aria-modal="true"
        aria-labelledby="voice-guide-title"
      >
        <div className="voice-guide-head">
          <span className="voice-guide-icon" aria-hidden="true">
            <IconSpeaker size={22} />
          </span>
          <div>
            <h3 id="voice-guide-title">用小爱音箱控制 MiniHomeMusic</h3>
            <p>
              第一次使用？先看看这些常用语音指令。之后也可以随时在左侧“语音帮助”页面查询全部指令。
            </p>
          </div>
        </div>
        <div className="voice-guide-scroll">
          <VoiceHelpContent themes={themes} compact />
        </div>
        <div className="modal-actions voice-guide-actions">
          <button type="button" className="btn btn-outline" onClick={onOpenHelp}>
            查看完整帮助
          </button>
          <button type="button" className="btn btn-primary" onClick={onDismiss}>
            我知道了，开始使用
          </button>
        </div>
      </div>
    </div>
  )
}
