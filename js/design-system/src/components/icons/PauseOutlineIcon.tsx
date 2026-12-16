import createIcon from './createIcon'

// Carbon's pause--outline
export default createIcon(({ size, color }) => (
  <svg
    width={size}
    height={size}
    viewBox="0 0 32 32"
    fill="none"
    xmlns="http://www.w3.org/2000/svg"
  >
    <path
      d="M14 10 12 10 12 22 14 22 14 10 14 10z"
      fill={color}
    />
    <path
      d="M20 10 18 10 18 22 20 22 20 10 20 10z"
      fill={color}
    />
    <path
      d="M16,4A12,12,0,1,1,4,16,12,12,0,0,1,16,4m0-2A14,14,0,1,0,30,16,14,14,0,0,0,16,2Z"
      fill={color}
    />
  </svg>
))
