import type { Settings } from '../types'
import { IconHelp, IconLibrary, IconSettings, IconSpeaker } from '../icons'
import { VoiceHelpContent } from './VoiceHelp'

interface HelpViewProps {
  settings: Settings
  onGoLibrary: () => void
  onOpenVoiceSettings: () => void
}

export function HelpView({ settings, onGoLibrary, onOpenVoiceSettings }: HelpViewProps) {
  const voiceEnabled = settings.voice_enabled !== false
  return (
    <div className="page help-page">
      <section className="help-hero">
        <div className="help-hero-copy">
          <p className="hero-kicker">
            <IconHelp size={16} />
            语音指令帮助
          </p>
          <h1>对小爱音箱这样说</h1>
          <p>
            MiniHomeMusic 支持自然口语播放本地歌曲、歌单和歌手歌曲。找不到本地内容时会自动在线搜索并下载到“自动下载”目录再播放。
            可以直接说下面的口令，也可以在前面加上“小爱同学”或“请”。
          </p>
          <div className="hero-actions">
            <button type="button" className="btn btn-primary" onClick={onGoLibrary}>
              <IconLibrary size={16} />
              去音乐库
            </button>
            <button type="button" className="btn btn-outline" onClick={onOpenVoiceSettings}>
              <IconSettings size={16} />
              {voiceEnabled ? '语音口令设置' : '启用语音口令'}
            </button>
          </div>
        </div>
        <div className={voiceEnabled ? 'help-voice-state is-on' : 'help-voice-state'}>
          <span className="help-voice-icon" aria-hidden="true">
            <IconSpeaker size={22} />
          </span>
          <div>
            <strong>{voiceEnabled ? '语音口令已启用' : '语音口令当前已关闭'}</strong>
            <span>
              {voiceEnabled
                ? '对已连接的小爱音箱说出下方口令即可控制播放。'
                : '请到“系统设置 → 账号与音箱”中勾选“启用语音口令”。'}
            </span>
          </div>
        </div>
      </section>

      {!voiceEnabled ? (
        <div className="banner banner-error" role="alert">
          <span>语音口令当前已关闭，开启后才能识别小爱音箱的语音指令。</span>
          <button type="button" className="text-link" onClick={onOpenVoiceSettings}>
            去开启
          </button>
        </div>
      ) : null}

      <VoiceHelpContent themes={settings.ai_recommend_themes} />
    </div>
  )
}
