import type { AIRecommendTheme, LibraryStatus, Playlist, View } from '../types'
import {
  IconHelp,
  IconLibrary,
  IconLog,
  IconQueue,
  IconRefresh,
  IconSearch,
  IconSettings,
} from '../icons'
import { cx, playlistThemeBadges, themesForPlaylist } from '../utils'

interface SidebarProps {
  view: View
  playlists: Playlist[]
  themes: AIRecommendTheme[]
  selectedPlaylist: string
  status: LibraryStatus
  version: string
  onNavigate: (view: View) => void
  onSelectPlaylist: (id: string) => void
  onRefreshLibrary: () => void
  onManagePlaylists: () => void
  onManageAIThemes: () => void
}

const navItems: Array<{ id: View; label: string; icon: typeof IconLibrary }> = [
  { id: 'library', label: '音乐库', icon: IconLibrary },
  { id: 'search', label: '在线搜歌', icon: IconSearch },
  { id: 'queue', label: '播放队列', icon: IconQueue },
  { id: 'help', label: '语音帮助', icon: IconHelp },
  { id: 'logs', label: '系统日志', icon: IconLog },
  { id: 'settings', label: '系统设置', icon: IconSettings },
]

export function Sidebar({
  view,
  playlists,
  themes,
  selectedPlaylist,
  status,
  version,
  onNavigate,
  onSelectPlaylist,
  onRefreshLibrary,
  onManagePlaylists,
  onManageAIThemes,
}: SidebarProps) {
  const systemPlaylists = playlists.filter((playlist) => playlist.kind !== 'folder')
  const folderPlaylists = playlists.filter((playlist) => playlist.kind === 'folder')
  const aiPlaylists = folderPlaylists.filter((playlist) => themesForPlaylist(playlist, themes).length > 0)
  const localFolderPlaylists = folderPlaylists.filter((playlist) => themesForPlaylist(playlist, themes).length === 0)

  const renderPlaylist = (playlist: Playlist) => {
    const active = view === 'library' && selectedPlaylist === playlist.id
    const badges = playlistThemeBadges(playlist, themes)
    return (
      <button
        key={playlist.id}
        type="button"
        className={cx('playlist-item', active && 'is-active', playlist.kind === 'folder' && 'is-folder')}
        onClick={() => onSelectPlaylist(playlist.id)}
        title={playlist.name}
      >
        <span className="playlist-name">
          <span className="playlist-name-text">{playlist.name}</span>
          {badges.ai ? (
            <span className="playlist-badge is-ai" title="AI 推荐主题歌单">
              AI
            </span>
          ) : null}
          {badges.scheduled ? (
            <span className="playlist-badge is-scheduled" title="已启用定时刷新">
              定时
            </span>
          ) : null}
        </span>
        <span className="playlist-count">{playlist.count}</span>
      </button>
    )
  }

  return (
    <aside className="sidebar">
      <div className="brand">
        <div className="brand-mark" aria-hidden="true">
          <span className="brand-disc" />
          <span className="brand-needle" />
        </div>
        <div className="brand-text">
          <div className="brand-name">MiniHomeMusic</div>
          <div className="brand-sub">小家音乐台</div>
        </div>
      </div>

      <nav className="nav" aria-label="主导航">
        {navItems.map((item) => {
          const Icon = item.icon
          const active = view === item.id
          return (
            <button
              key={item.id}
              type="button"
              className={cx('nav-item', active && 'is-active')}
              aria-current={active ? 'page' : undefined}
              aria-label={item.label}
              title={item.label}
              onClick={() => onNavigate(item.id)}
            >
              <Icon size={19} />
              <span>{item.label}</span>
              {item.id === 'queue' && status.tracks > 0 ? <span className="nav-dot" /> : null}
            </button>
          )
        })}
      </nav>

      <div className="sidebar-playlists">
        <div className="sidebar-section-head">
          <span>歌单</span>
          <div className="sidebar-section-actions">
            <button
              type="button"
              className={cx('icon-btn subtle', status.scanning && 'is-spinning')}
              onClick={onRefreshLibrary}
              title={status.scanning ? '正在扫描曲库' : '重新扫描曲库'}
              aria-label={status.scanning ? '正在扫描曲库' : '重新扫描曲库'}
              disabled={status.scanning}
            >
              <IconRefresh size={16} />
            </button>
          </div>
        </div>
        <div className="playlist-list">
          {systemPlaylists.map(renderPlaylist)}
          {themes.length > 0 ? (
            <div className="sidebar-playlist-group">
              <div className="sidebar-group-head">
                <span>AI 推荐主题</span>
                <button
                  type="button"
                  className="icon-btn subtle sidebar-group-manage"
                  onClick={onManageAIThemes}
                  title="管理 AI 推荐主题"
                  aria-label="管理 AI 推荐主题"
                >
                  <IconSettings size={14} />
                </button>
              </div>
              {aiPlaylists.length > 0 ? (
                aiPlaylists.map(renderPlaylist)
              ) : (
                <p className="sidebar-group-empty">暂无歌单</p>
              )}
            </div>
          ) : null}
          <div className="sidebar-playlist-group">
            <div className="sidebar-group-head">
              <span>本地文件夹歌单</span>
              <button
                type="button"
                className="icon-btn subtle sidebar-group-manage"
                onClick={onManagePlaylists}
                title="管理本地文件夹歌单"
                aria-label="管理本地文件夹歌单"
              >
                <IconSettings size={14} />
              </button>
            </div>
            {localFolderPlaylists.length > 0 ? (
              localFolderPlaylists.map(renderPlaylist)
            ) : (
              <p className="sidebar-group-empty">暂无歌单</p>
            )}
          </div>
        </div>
      </div>

      <div className="sidebar-footer">
        <span className={cx('status-dot', status.scanning && 'is-pulsing')} />
        <span>{status.scanning ? '正在扫描曲库…' : `曲库 ${status.tracks} 首`}</span>
        <span className="sidebar-version">v{version}</span>
      </div>
    </aside>
  )
}
