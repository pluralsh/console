import createIcon from './createIcon'

// angle brackets around a slash, the usual "code" glyph
export default createIcon(({ size, color }) => (
  <svg
    width={size}
    viewBox="0 0 16 16"
    fill="none"
    xmlns="http://www.w3.org/2000/svg"
  >
    <path
      d="M5 4.5 1.5 8 5 11.5M11 4.5 14.5 8 11 11.5M9.25 3 6.75 13"
      stroke={color}
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  </svg>
))
