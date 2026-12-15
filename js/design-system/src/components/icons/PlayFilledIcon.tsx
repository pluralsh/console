import createIcon from './createIcon'

// play--filled--alt from IBM Carbon (@carbon/icons, Apache-2.0)
export default createIcon(({ size, color }) => (
  <svg
    width={size}
    viewBox="0 0 32 32"
    fill="none"
    xmlns="http://www.w3.org/2000/svg"
  >
    <path
      d="M7,28a1,1,0,0,1-1-1V5a1,1,0,0,1,1.4819-.8763l20,11a1,1,0,0,1,0,1.7525l-20,11A1.0005,1.0005,0,0,1,7,28Z"
      fill={color}
    />
  </svg>
))
