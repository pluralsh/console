import createIcon from './createIcon'

// a terminal window with its prompt, like an editor's "run command" glyph
export default createIcon(({ size, color }) => (
  <svg
    width={size}
    viewBox="0 0 16 16"
    fill="none"
    xmlns="http://www.w3.org/2000/svg"
  >
    <rect
      x="1.5"
      y="2.5"
      width="13"
      height="11"
      rx="2"
      stroke={color}
    />
    <path
      d="m4.5 6 2 2-2 2"
      stroke={color}
      strokeLinecap="round"
      strokeLinejoin="round"
    />
    <path
      d="M8.5 10.5h3"
      stroke={color}
      strokeLinecap="round"
    />
  </svg>
))
