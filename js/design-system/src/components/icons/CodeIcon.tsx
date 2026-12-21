import createIcon from './createIcon'

// angle brackets around a slash, the usual "code" glyph, drawn to the box's
// edges like the other icons so it reads at the same size
export default createIcon(({ size, color }) => (
  <svg
    width={size}
    viewBox="0 0 16 16"
    fill="none"
    xmlns="http://www.w3.org/2000/svg"
  >
    <path
      d="M5.5 2.5 0.5 8l5 5.5M10.5 2.5l5 5.5-5 5.5M9.75 1 6.25 15"
      stroke={color}
      strokeLinecap="round"
      strokeLinejoin="round"
    />
  </svg>
))
