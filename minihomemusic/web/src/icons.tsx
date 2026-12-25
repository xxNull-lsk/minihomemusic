import type { SVGProps } from 'react'

type IconProps = SVGProps<SVGSVGElement> & { size?: number }

function base({ size = 20, ...props }: IconProps) {
  return {
    width: size,
    height: size,
    viewBox: '0 0 24 24',
    fill: 'none',
    stroke: 'currentColor',
    strokeWidth: 1.7,
    strokeLinecap: 'round' as const,
    strokeLinejoin: 'round' as const,
    'aria-hidden': true,
    ...props,
  }
}

export const IconLibrary = (p: IconProps) => (
  <svg {...base(p)}>
    <circle cx="12" cy="12" r="8.5" />
    <circle cx="12" cy="12" r="2.2" fill="currentColor" stroke="none" />
    <path d="M12 3.5v4M20.5 12h-4M12 20.5v-4M3.5 12h4" />
  </svg>
)

export const IconSearch = (p: IconProps) => (
  <svg {...base(p)}>
    <circle cx="10.8" cy="10.8" r="6.6" />
    <path d="m16 16 4.5 4.5" />
  </svg>
)

export const IconQueue = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 6.5h10M4 12h10M4 17.5h6" />
    <path d="M18 9.5v8.2a1.8 1.8 0 1 1-1.3-1.7" />
    <circle cx="16.7" cy="16.2" r="0.8" fill="currentColor" stroke="none" />
  </svg>
)

export const IconSettings = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 7h9M17 7h3M4 17h3M11 17h9" />
    <circle cx="15" cy="7" r="2.2" />
    <circle cx="9" cy="17" r="2.2" />
  </svg>
)

export const IconPlay = (p: IconProps) => (
  <svg {...base(p)} fill="currentColor" stroke="none">
    <path d="M8.2 5.6a1 1 0 0 1 1.52-.85l8.4 5.25a1.2 1.2 0 0 1 0 2.03l-8.4 5.25a1 1 0 0 1-1.52-.85V5.6Z" />
  </svg>
)

export const IconPause = (p: IconProps) => (
  <svg {...base(p)} fill="currentColor" stroke="none">
    <rect x="6.5" y="5" width="4" height="14" rx="1.2" />
    <rect x="13.5" y="5" width="4" height="14" rx="1.2" />
  </svg>
)

export const IconPrevAlt = (p: IconProps) => (
  <svg {...base(p)} fill="currentColor" stroke="none">
    <rect x="5" y="6" width="2.2" height="12" rx="1" />
    <path d="M18.6 6.8a1 1 0 0 0-1.52-.85l-7.6 4.5a1.1 1.1 0 0 0 0 1.9l7.6 4.5a1 1 0 0 0 1.52-.85V6.8Z" />
  </svg>
)

export const IconNext = (p: IconProps) => (
  <svg {...base(p)} fill="currentColor" stroke="none">
    <rect x="16.8" y="6" width="2.2" height="12" rx="1" />
    <path d="M5.4 6.8a1 1 0 0 1 1.52-.85l7.6 4.5a1.1 1.1 0 0 1 0 1.9l-7.6 4.5a1 1 0 0 1-1.52-.85V6.8Z" />
  </svg>
)

export const IconHeart = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M12 19.8 5.2 13.4a4.5 4.5 0 0 1 0-6.5 4.3 4.3 0 0 1 6.1 0l.7.7.7-.7a4.3 4.3 0 0 1 6.1 0 4.5 4.5 0 0 1 0 6.5L12 19.8Z" />
  </svg>
)

export const IconHeartFilled = (p: IconProps) => (
  <svg {...base(p)} fill="currentColor" stroke="none">
    <path d="M12 20.2 4.9 13.5a4.8 4.8 0 0 1 0-6.9 4.6 4.6 0 0 1 6.5 0l.6.6.6-.6a4.6 4.6 0 0 1 6.5 0 4.8 4.8 0 0 1 0 6.9L12 20.2Z" />
  </svg>
)

export const IconVolume = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 9.5h3.2L12 5.8v12.4l-4.8-3.7H4V9.5Z" />
    <path d="M15.5 9a4.2 4.2 0 0 1 0 6M18 6.5a7.6 7.6 0 0 1 0 11" />
  </svg>
)

export const IconVolumeLow = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 9.5h3.2L12 5.8v12.4l-4.8-3.7H4V9.5Z" />
    <path d="M15.5 9a4.2 4.2 0 0 1 0 6" />
  </svg>
)

export const IconVolumeMute = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 9.5h3.2L12 5.8v12.4l-4.8-3.7H4V9.5Z" />
    <path d="m16 9.5 5 5M21 9.5l-5 5" />
  </svg>
)

export const IconRepeatAll = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M17 3.5 20 6l-3 2.5M4 11V9.5A3.5 3.5 0 0 1 7.5 6H20M7 20.5 4 18l3-2.5M20 13v1.5a3.5 3.5 0 0 1-3.5 3.5H4" />
  </svg>
)

export const IconRepeatOne = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M17 3.5 20 6l-3 2.5M4 11V9.5A3.5 3.5 0 0 1 7.5 6H20M7 20.5 4 18l3-2.5M20 13v1.5a3.5 3.5 0 0 1-3.5 3.5H4" />
    <path d="M11.3 10.2 13 9v5.4" strokeWidth={1.6} />
  </svg>
)

export const IconShuffle = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M3.5 7h2.6c4.8 0 7.2 10 12 10h2.4M17 14l3 3-3 3M3.5 17h2.6c1.5 0 2.7-1 3.8-2.4M14 7h6M17 4l3 3-3 3M13.9 14.7c1 1.4 2.2 2.3 4.2 2.3" />
  </svg>
)

export const IconSequence = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 7h16M4 12h10M4 17h13" />
    <path d="m17 15 3 2-3 2" />
  </svg>
)

export const IconSpeaker = (p: IconProps) => (
  <svg {...base(p)}>
    <rect x="6" y="3.5" width="12" height="17" rx="3" />
    <circle cx="12" cy="14.3" r="3" />
    <circle cx="12" cy="7.4" r="1" fill="currentColor" stroke="none" />
  </svg>
)

export const IconHeadphones = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 14v-2a8 8 0 0 1 16 0v2" />
    <rect x="3" y="13" width="4" height="7" rx="2" />
    <rect x="17" y="13" width="4" height="7" rx="2" />
  </svg>
)

export const IconRefresh = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M20 11a8 8 0 0 0-14.7-3.5L4 9M4 5v4h4M4 13a8 8 0 0 0 14.7 3.5L20 15M20 19v-4h-4" />
  </svg>
)

export const IconTrash = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4.5 7h15M9 7V4.8h6V7M6.5 7l.8 12.2h9.4L17.5 7M10 11v4.5M14 11v4.5" />
  </svg>
)

export const IconClose = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="m6 6 12 12M18 6 6 18" />
  </svg>
)

export const IconCheck = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="m5 12.5 4.5 4.5L19 7" />
  </svg>
)

export const IconLog = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 6h9M4 12h7M4 18h7" />
    <circle cx="16.5" cy="14.5" r="4.2" />
    <path d="M16.5 12.3v2.4l1.7 1.1" />
  </svg>
)

export const IconChevron = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="m7 9.5 5 5 5-5" />
  </svg>
)

export const IconNote = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M9 17.5V6.2l10-2v10.6" />
    <ellipse cx="6.5" cy="17.5" rx="2.5" ry="2" />
    <ellipse cx="16.5" cy="14.8" rx="2.5" ry="2" />
  </svg>
)

export const IconHelp = (p: IconProps) => (
  <svg {...base(p)}>
    <circle cx="12" cy="12" r="8.5" />
    <path d="M9.4 9.5a2.7 2.7 0 1 1 4.2 2.3c-.9.6-1.6 1.1-1.6 2.1" />
    <circle cx="12" cy="17.2" r="0.9" fill="currentColor" stroke="none" />
  </svg>
)

export const IconSparkles = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M11 3.5 12.7 8l4.5 1.7-4.5 1.7L11 15.9l-1.7-4.5L4.8 9.7 9.3 8 11 3.5Z" />
    <path d="m18.2 14.8.9 2.3 2.3.9-2.3.9-.9 2.3-.9-2.3-2.3-.9 2.3-.9.9-2.3Z" />
  </svg>
)

export const IconFolder = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M3.5 7.2A2.2 2.2 0 0 1 5.7 5h4l2 2.2h6.6a2.2 2.2 0 0 1 2.2 2.2v7.4a2.2 2.2 0 0 1-2.2 2.2H5.7a2.2 2.2 0 0 1-2.2-2.2V7.2Z" />
    <path d="M3.8 9.6h16.4" />
  </svg>
)

export const IconQrCode = (p: IconProps) => (
  <svg {...base(p)}>
    <rect x="4" y="4" width="6" height="6" rx="1.2" />
    <rect x="14" y="4" width="6" height="6" rx="1.2" />
    <rect x="4" y="14" width="6" height="6" rx="1.2" />
    <path d="M14 14h2.2v2.2H14zM17.8 14H20v2.2h-2.2zM14 17.8h2.2V20H14zM17.8 17.8H20V20h-2.2z" />
  </svg>
)

export const IconClock = (p: IconProps) => (
  <svg {...base(p)}>
    <circle cx="12" cy="12" r="8.5" />
    <path d="M12 7.5V12l3 2" />
  </svg>
)

export const IconArrowRight = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 12h15M14 6.5l5.5 5.5-5.5 5.5" />
  </svg>
)

export const IconDownload = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M12 4v10.5M7.5 10.5 12 15l4.5-4.5" />
    <path d="M4.5 17.5v1.2a1.3 1.3 0 0 0 1.3 1.3h12.4a1.3 1.3 0 0 0 1.3-1.3v-1.2" />
  </svg>
)

export const IconPlus = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M12 5v14M5 12h14" />
  </svg>
)

export const IconCopy = (p: IconProps) => (
  <svg {...base(p)}>
    <rect x="8.5" y="8.5" width="10.5" height="10.5" rx="2.2" />
    <path d="M15.5 8.5V6.2A2.2 2.2 0 0 0 13.3 4H6.2A2.2 2.2 0 0 0 4 6.2v7.1a2.2 2.2 0 0 0 2.2 2.2h2.3" />
  </svg>
)

export const IconMove = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M4 7.5h7.5M4 12h5.5M4 16.5h7.5" />
    <path d="M14 12h6M17 9l3 3-3 3" />
  </svg>
)

export const IconShield = (p: IconProps) => (
  <svg {...base(p)}>
    <path d="M12 3.5 5 6.2v5.1c0 4.3 2.8 7.5 7 9.2 4.2-1.7 7-4.9 7-9.2V6.2L12 3.5Z" />
    <path d="m9.2 12.1 2 2 3.6-4" />
  </svg>
)
