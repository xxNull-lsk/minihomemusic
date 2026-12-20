import { useEffect, useState } from 'react'
import { IconNote } from '../icons'
import { cx } from '../utils'

interface CoverArtProps {
  src?: string
  alt?: string
  className?: string
  rounded?: 'circle' | 'square'
  seed?: string
}

function toneFor(seed: string): number {
  let hash = 0
  for (let i = 0; i < seed.length; i += 1) {
    hash = (hash * 31 + seed.charCodeAt(i)) >>> 0
  }
  return hash % 6
}

export function CoverArt({ src, alt = '', className, rounded = 'square', seed = '' }: CoverArtProps) {
  const [failed, setFailed] = useState(false)
  useEffect(() => {
    setFailed(false)
  }, [src])
  const tone = toneFor(seed || src || alt)
  const classes = cx('cover-art', `cover-tone-${tone}`, rounded === 'circle' && 'is-circle', className)
  if (!src || failed) {
    return (
      <div className={classes} role="img" aria-label={alt || '默认封面'}>
        <span className="cover-groove" aria-hidden="true" />
        <IconNote size={22} />
      </div>
    )
  }
  return (
    <div className={classes}>
      <img
        src={src}
        alt={alt}
        loading="lazy"
        draggable={false}
        onError={() => setFailed(true)}
      />
    </div>
  )
}
