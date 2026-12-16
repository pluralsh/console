import createIcon from './createIcon'

export default createIcon(({ size, color }) => (
  <svg
    width={size}
    height={size}
    viewBox="0 0 16 16"
    fill="none"
    xmlns="http://www.w3.org/2000/svg"
  >
    <rect
      x="1.5"
      y="2.5"
      width="13"
      height="11"
      rx="1"
      stroke={color}
    />
    <circle
      cx="5"
      cy="6"
      r="1.25"
      fill={color}
    />
    <path
      d="M2 12L6 8.5L8.5 10.75L11 7.5L14.5 11"
      stroke={color}
      strokeLinejoin="round"
    />
  </svg>
))
