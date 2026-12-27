import { useEffect, useRef, useState, type FormEvent } from 'react'
import { api } from '../api'
import type { DirectoryEntry } from '../types'
import { IconArrowRight, IconClose, IconFolder, IconRefresh } from '../icons'

interface DirectoryPickerProps {
  title?: string
  onSelect: (path: string) => void
  onClose: () => void
}

export function DirectoryPicker({ title = '选择文件夹', onSelect, onClose }: DirectoryPickerProps) {
  const [path, setPath] = useState('')
  const [parent, setParent] = useState('')
  const [root, setRoot] = useState('/')
  const [writable, setWritable] = useState(true)
  const [dirs, setDirs] = useState<DirectoryEntry[]>([])
  const [pathInput, setPathInput] = useState('/')
  const [loading, setLoading] = useState(true)
  const [error, setError] = useState('')
  const requestIdRef = useRef(0)

  const loadDirectory = async (target?: string) => {
    const requestId = ++requestIdRef.current
    setLoading(true)
    setError('')
    try {
      const result = await api.listDirectories(target)
      if (requestId !== requestIdRef.current) return
      setPath(result.path)
      setParent(result.parent || '')
      setRoot(result.root || '/')
      setWritable(result.writable !== false)
      setDirs(result.dirs || [])
      setPathInput(result.path)
    } catch (err) {
      if (requestId !== requestIdRef.current) return
      setError(err instanceof Error ? err.message : '读取目录失败')
    } finally {
      if (requestId === requestIdRef.current) setLoading(false)
    }
  }

  useEffect(() => {
    void loadDirectory('')
    return () => {
      requestIdRef.current++
    }
    // 从根目录开始浏览，挂载时只加载一次。
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const submitPath = (event: FormEvent<HTMLFormElement>) => {
    event.preventDefault()
    const value = pathInput.trim()
    if (!value) {
      setError('请输入目录路径')
      return
    }
    void loadDirectory(value)
  }

  const atRoot = Boolean(path) && path === root
  const selectable = Boolean(path) && !loading && !atRoot && writable

  return (
    <div
      className="modal-backdrop directory-picker-backdrop"
      role="presentation"
      onClick={onClose}
    >
      <div
        className="modal-card directory-picker-modal"
        role="dialog"
        aria-modal="true"
        aria-labelledby="directory-picker-title"
        onClick={(event) => event.stopPropagation()}
      >
        <div className="directory-picker-head">
          <div>
            <h3 id="directory-picker-title">{title}</h3>
            <p>从最上层文件夹开始浏览，点击文件夹进入，选好后点击右下角“选择当前目录”。</p>
          </div>
          <button
            type="button"
            className="icon-btn directory-picker-close"
            onClick={onClose}
            aria-label="关闭目录选择"
            title="关闭"
          >
            <IconClose size={18} />
          </button>
        </div>

        <div className="directory-picker-toolbar">
          <button
            type="button"
            className="btn btn-ghost"
            onClick={() => void loadDirectory(parent)}
            disabled={!parent || loading}
            title="返回上一级目录"
          >
            上一级
          </button>
          <button
            type="button"
            className="btn btn-ghost"
            onClick={() => void loadDirectory(root)}
            disabled={!root || loading || path === root}
            title="回到最上层"
          >
            最上层
          </button>
          <form className="directory-picker-path-form" onSubmit={submitPath}>
            <input
              type="text"
              value={pathInput}
              onChange={(event) => setPathInput(event.target.value)}
              placeholder="/"
              aria-label="输入目录路径"
              spellCheck={false}
            />
            <button type="submit" className="btn btn-outline" disabled={loading}>
              前往
            </button>
          </form>
        </div>

        {error ? (
          <div className="banner banner-error directory-picker-error" role="alert">
            <span>{error}</span>
            <button type="button" className="text-link" onClick={() => void loadDirectory(path || root)}>
              <IconRefresh size={14} />
              重试
            </button>
          </div>
        ) : null}

        <div className="directory-picker-list" role="listbox" aria-label="文件夹列表">
          {loading && dirs.length === 0 ? (
            <div className="directory-picker-empty">
              <IconRefresh size={22} className="spin" />
              <span>正在读取目录…</span>
            </div>
          ) : dirs.length === 0 ? (
            <div className="directory-picker-empty">
              <span>此目录下没有子文件夹</span>
            </div>
          ) : (
            dirs.map((entry) => (
              <button
                type="button"
                key={entry.path}
                className="directory-picker-row"
                onClick={() => void loadDirectory(entry.path)}
                title={entry.path}
                role="option"
                aria-selected={false}
              >
                <IconFolder size={18} />
                <span>{entry.name}</span>
                <IconArrowRight size={15} />
              </button>
            ))
          )}
        </div>

        <div className="directory-picker-footer">
          <div className="directory-picker-current">
            <span>当前目录</span>
            <code title={path}>{path || '/'}</code>
            {atRoot ? (
              <em className="directory-picker-warning">最上层文件夹不能直接选择，请进入一个文件夹。</em>
            ) : !writable ? (
              <em className="directory-picker-warning">当前目录没有读写权限，无法作为音乐目录。</em>
            ) : null}
          </div>
          <div className="modal-actions directory-picker-actions">
            <button type="button" className="btn btn-outline" onClick={onClose}>
              取消
            </button>
            <button
              type="button"
              className="btn btn-primary"
              onClick={() => {
                if (selectable) onSelect(path)
              }}
              disabled={!selectable}
            >
              选择当前目录
            </button>
          </div>
        </div>
      </div>
    </div>
  )
}
