// Original sprite artwork. Draw directly on a low-resolution pixel grid.
const sharp = require('sharp')
let W,
  H,
  data,
  seed = 884
function rand(n) {
  seed = (seed * 16807) % 2147483647
  return Math.floor((seed / 2147483647) * n)
}
function init(w, h) {
  W = w
  H = h
  data = Buffer.alloc(w * h * 4)
}
function save(name) {
  sharp(data, { raw: { width: W, height: H, channels: 4 } })
    .png()
    .toFile('public/' + name + '.png')
}
const rgb = (s) => (typeof s === 'number' ? s : parseInt(s, 16))
function mix(a, b, n) {
  a = rgb(a)
  b = rgb(b)
  n = Math.max(0, Math.min(n, 1))
  return [16, 8, 0].reduce(
    (v, k) => v + (Math.round(((a >> k) & 255) * (1 - n) + ((b >> k) & 255) * n) << k),
    0,
  )
}
function dot(x, y, c) {
  x = Math.round(x)
  y = Math.round(y)
  if (x < 0 || y < 0 || x >= W || y >= H) return
  data.writeUInt32BE(rgb(c) * 256 + 255, (y * W + x) * 4)
}
function box(x, y, w, h, c) {
  for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) dot(x + i, y + j, c)
}
function oval(x, y, w, h, c) {
  for (let j = -h; j <= h; j++) {
    const r = Math.round(w * Math.sqrt(1 - (j * j) / (h * h)))
    box(x - r, y + j, 2 * r + 1, 1, c)
  }
}
function poly(points, c) {
  for (let y = 0; y < H; y++) {
    let cuts = []
    points.forEach(([x1, y1], i) => {
      const [x2, y2] = points[(i + 1) % points.length]
      if ((y1 <= y && y2 > y) || (y2 <= y && y1 > y))
        cuts.push(Math.round(x1 + ((x2 - x1) * (y - y1)) / (y2 - y1)))
    })
    cuts.sort((a, b) => a - b)
    for (let i = 0; i < cuts.length; i += 2) box(cuts[i], y, cuts[i + 1] - cuts[i] + 1, 1, c)
  }
}
function star(x, y, r, c = 'fffabd') {
  box(x - r, y, 2 * r + 1, 1, c)
  box(x, y - r, 1, 2 * r + 1, c)
  if (r >= 3) box(x - 1, y - 1, 3, 3, c)
  dot(x, y, 'ffffff')
}
const palettes = [
  ['170c47', '7227cf', 'ff87dc', '9133c1', '50209c', '291560', '140d35', 'ffcbf4'],
  ['421843', 'bd453e', 'ffbf51', 'e27137', 'a53532', '691c35', '2f102c', 'fff3bf'],
  ['340d75', '862bdd', 'ff92da', 'ba43c0', '762391', '401369', '230e45', 'fff1ff'],
  ['081955', '14699a', '5effec', '2189a4', '11527c', '0c3356', '081833', 'c0fffe'],
]
function tree(x, y, h, c) {
  box(x, y - h, 1, h, c)
  for (let j = 2; j < h; j++) {
    let w = Math.floor((j % Math.ceil(h / 4)) * 0.55 + j * 0.12)
    box(x - w, y - h + j, w * 2 + 1, 1, c)
  }
}
function scene(id) {
  const [night, mid, horizon, far, rock, near, dark, light] = palettes[id]
  const cx = id ? W / 2 : W * 0.72,
    cy = H * 0.61
  for (let y = 0; y < H; y++)
    for (let x = 0; x < W; x++) {
      const d = Math.hypot((x - cx) * 0.73, y - cy)
      let t = Math.min(1, y / cy)
      let col = t < 0.68 ? mix(night, mid, t / 0.68) : mix(mid, horizon, (t - 0.68) / 0.32)
      dot(x, y, mix(col, light, 0.76 - (d / H) * 1.3))
    }
  for (let i = 0; i < W * 0.44; i++) {
    let x = rand(W),
      y = rand(H * 0.48)
    if (rand(12) === 0) star(x, y, 1 + rand(2), light)
    else dot(x, y, mix(mid, light, rand(10) / 10))
  }
  for (let i = 0; i < (id ? 3 : 8); i++) {
    let x = rand(W),
      y = rand(H * 0.38)
    for (let j = 0; j < 14; j++) dot(x + j, y - Math.floor(j / 2), mix(light, night, j / 14))
  }
  // Layered clouds
  for (let i = 0; i < W / 11; i++) {
    let x = rand(W),
      y = rand(H * 0.34) + Math.floor(H * 0.24),
      r = rand(7) + 2
    let color = mix(mid, horizon, (y / H - 0.16) * 1.9)
    for (let j = 0; j < 5; j++) {
      let a = x + rand(r * 4),
        b = rand(r) + 1
      oval(a, y, b * 2, b, mix(color, light, 0.28))
      oval(a, y + 2, b * 2 + 1, b, color)
    }
    box(x - 2 * r, y + r * 0.5, 8 * r, 2, color)
  }
  const line = Math.floor(H * 0.77)
  for (let k = 0; k < 3; k++) {
    let color = [far, rock, near][k],
      snow = [horizon, far, rock][k]
    for (let x = -30; x < W + 30; x += 10 + rand(32)) {
      const h = rand(Math.floor(H * 0.26)) + Math.floor(H * (0.28 - 0.072 * k)),
        slope = 0.6 + rand(9) * 0.1
      let noise = 0
      for (let j = -h; j < h; j++) {
        noise += (rand(3) - 1) * 0.8
        noise *= 0.89
        const hei = Math.round(h - Math.abs(j) * slope + noise)
        if (hei < 0) continue
        box(x + j, line - hei, 1, hei, color)
        if (j < 0 && hei > h * 0.42)
          box(x + j, line - hei, 1, Math.max(1, Math.floor((h * 0.52 + j * 0.6) * 0.6) + rand(4)), snow)
        if (k === 2 && rand(3) === 0) tree(x + j, line - hei + 3, rand(8) + 3, color)
      }
    }
  }
  for (let y = line; y < H; y++) {
    box(0, y, W, 1, mix(rock, dark, (y - line) / (H - line)))
    for (let i = 0; i < W / 5; i++) {
      let x = rand(W)
      box(x, y, 1 + rand(12), 1, mix(near, Math.abs(x - cx) < rand(H) ? light : horizon, rand(8) / 10))
    }
  }
  for (let x = 0; x < W; x++) {
    const f = Math.abs(x - W / 2) / (W * 0.5)
    const hi = Math.round(H * (0.02 + 0.17 * f ** 3) + rand(3))
    box(x, H - hi, 1, hi, dark)
    if (rand(4) === 0) tree(x, H - hi + 2, Math.round(rand(H * 0.45) * f ** 3) + 3, dark)
  }
}
const ink = '32102f',
  gold = 'ffbf22',
  shine = 'fff591',
  amber = 'f47a13',
  shadow = 'b93b16'
function coin(x, y, r, flat = 1) {
  const w = Math.max(2, Math.round(r * flat))
  for (let k = Math.ceil(r * 0.2); k >= 0; k--) {
    oval(x + k, y + Math.floor(k * 0.4), w + 1, r + 1, ink)
  }
  for (let k = Math.ceil(r * 0.2); k >= 0; k--) {
    oval(x + k, y + Math.floor(k * 0.4), w, r, k % 2 ? shadow : amber)
  }
  oval(x, y, w, r, shine)
  oval(x, y + 1, w - 1, r - 1, gold)
  if (r > 4) {
    oval(x, y, Math.max(1, w - 2), r - 2, amber)
    oval(x, y, Math.max(1, w - 3), r - 3, shine)
    oval(x, y - 1, Math.max(1, w - 3), r - 3, gold)
  }
  if (r >= 9) {
    let u = r * 0.62
    for (let j = 1; j >= 0; j--) {
      const a = [
        [0, -1],
        [0.26, -0.32],
        [1, -0.28],
        [0.44, 0.2],
        [0.6, 0.92],
        [0, 0.55],
        [-0.6, 0.92],
        [-0.44, 0.2],
        [-1, -0.28],
        [-0.26, -0.32],
      ]
      poly(
        a.map(([i, k]) => [x + i * u * flat, y + k * u + j * 2]),
        j ? shadow : shine,
      )
    }
  } else box(x, y - r / 2, 1, r, shine)
}
function chest(x, y) {
  const outline = '220f40',
    plum = '441254',
    purple = '6c22a2',
    pink = 'e76cf6'
  function rect(a, b, w, h, c) {
    box(x + a, y + b, w, h, c)
  }
  function shape(p, c) {
    poly(
      p.map(([a, b]) => [x + a, y + b]),
      c,
    )
  }
  // Cliff with a gold-lit lip
  for (let j = 0; j < 25; j++) {
    let size = 78 - j * 2 + rand(9)
    rect(-size, 21 + j, size * 2, 1, j < 2 ? 'ed84ff' : j < 6 ? '823dd7' : '321258')
    for (let i = 0; i < 15; i++)
      rect(
        rand(size * 2) - size,
        21 + j,
        1 + rand(8),
        1,
        j < 4 ? 'ffc073' : rand(2) ? '56258d' : '200d4a',
      )
  }
  oval(x, y + 22, 65, 4, '301040')
  // Open arched lid
  shape(
    [
      [-41, 0],
      [-48, -26],
      [-48, -38],
      [-41, -46],
      [-34, -49],
      [20, -49],
      [34, -44],
      [41, -32],
      [43, -10],
      [30, 3],
    ],
    outline,
  )
  shape(
    [
      [-38, 0],
      [-46, -27],
      [-46, -37],
      [-39, -45],
      [-33, -47],
      [19, -47],
      [31, -43],
      [38, -33],
      [41, -10],
      [30, 2],
    ],
    purple,
  )
  rect(-35, -47, 57, 3, pink)
  for (let a of [-37, 9, 24]) {
    shape(
      [
        [a, -46],
        [a + 6, -46],
        [a + 13, -38],
        [a + 18, -13],
        [a + 11, -11],
        [a + 6, -37],
      ],
      amber,
    )
    rect(a, -46, 6, 3, shine)
  }
  shape(
    [
      [-39, -2],
      [-46, -32],
      [-44, -39],
      [-38, -43],
      [17, -43],
      [25, -36],
      [31, -4],
    ],
    outline,
  )
  shape(
    [
      [-37, -2],
      [-44, -32],
      [-42, -38],
      [-37, -41],
      [16, -41],
      [23, -35],
      [29, -5],
    ],
    gold,
  )
  rect(-37, -41, 52, 2, shine)
  shape(
    [
      [-34, 0],
      [-41, -33],
      [-36, -37],
      [15, -37],
      [20, -33],
      [26, -3],
    ],
    plum,
  )
  for (let i = 0; i < 26; i++)
    rect(-39 + Math.floor(i / 4), -33 + i, 58, 1, mix('722169', 'ffb433', i / 25))
  for (let i = 0; i < 55; i++) {
    let a = rand(68) - 33
    coin(x + a, y - 6 - rand(16) + Math.floor(Math.abs(a) * 0.23), 3 + rand(3), 0.98)
  }
  for (let i = 0; i < 32; i++)
    oval(x + rand(59) - 30, y - 9 - rand(10), 4, 3, rand(2) ? shine : 'fffed2')
  // Bevelled base, front and right faces
  shape(
    [
      [-43, -11],
      [29, -11],
      [46, -15],
      [46, 14],
      [29, 25],
      [-41, 25],
    ],
    outline,
  )
  shape(
    [
      [28, -8],
      [44, -12],
      [44, 13],
      [28, 22],
    ],
    shadow,
  )
  shape(
    [
      [30, -6],
      [42, -10],
      [42, 10],
      [30, 17],
    ],
    plum,
  )
  for (let i = 0; i < 3; i++)
    shape(
      [
        [31, -4 + i * 7],
        [40, -8 + i * 7],
        [40, -4 + i * 7],
        [31, i * 7],
      ],
      purple,
    )
  rect(-40, -9, 68, 32, shadow)
  rect(-39, -8, 67, 29, gold)
  rect(-36, -5, 61, 23, plum)
  for (let i = 0; i < 3; i++) {
    rect(-36, -4 + i * 7, 61, 6, purple)
    rect(-36, -4 + i * 7, 61, 1, 'b341da')
  }
  for (let a of [-37, -30, 14, 21]) {
    rect(a, -8, 5, 29, shadow)
    rect(a, -8, 4, 27, gold)
    rect(a, -8, 1, 27, shine)
    for (let b of [0, 14]) rect(a + 1, b, 2, 2, amber)
  }
  rect(-41, -10, 70, 7, amber)
  rect(-41, -10, 70, 5, gold)
  rect(-41, -10, 70, 2, shine)
  rect(-39, 19, 67, 2, shine)
  rect(-16, -8, 19, 18, outline)
  rect(-14, -9, 15, 18, amber)
  rect(-14, -9, 15, 16, shine)
  rect(-13, -7, 13, 14, gold)
  rect(-9, -5, 5, 5, plum)
  rect(-8, 0, 3, 4, plum)
  for (let i = 0; i < 30; i++) {
    let a = (rand(2) ? 1 : -1) * (34 + rand(35))
    coin(x + a, y + 20 - rand(7), rand(3) + 2, 1)
  }
  for (const [a, b, r, f] of [
    [-71, -28, 7, 0.65],
    [-35, -55, 6, 0.8],
    [-10, -39, 9, 0.8],
    [13, -60, 5, 0.6],
    [55, -38, 9, 0.86],
    [72, -7, 6, 0.5],
    [-55, -5, 4, 0.6],
    [38, -53, 4, 0.73],
  ])
    coin(x + a, y + b, r, f)
  for (const [a, b, r] of [
    [-81, -12, 3],
    [-59, -48, 4],
    [-36, -26, 2],
    [-27, -13, 4],
    [4, -22, 3],
    [31, -33, 2],
    [63, -49, 3],
    [55, -14, 4],
    [78, -27, 2],
    [-39, 17, 2],
    [25, 3, 3],
    [-1, -44, 2],
  ])
    star(x + a, y + b, r)
}
function tickets() {
  for (let t = 0; t < 2; t++) {
    for (let j = -19; j <= 19; j++)
      for (let i = -32; i <= 32; i++) {
        const x = Math.round(i * 0.932 + (t ? j : -j) * 0.36) + W / 2 + (t ? 3 : -3)
        const y = Math.round(j * 0.932 + (t ? -i : i) * 0.36) + H / 2 + (t ? 3 : -4)
        const edge = Math.min(
          19 - Math.abs(j),
          32 - Math.abs(i),
          Math.round(Math.hypot(32 - Math.abs(i), j)) - 4,
        )
        if (edge < 0) continue
        let c =
          edge < 2
            ? '430f52'
            : edge === 2
              ? 'fffddb'
              : edge <= 4
                ? 'ffb04b'
                : edge === 5
                  ? 'e03583'
                  : t
                    ? 'ff75be'
                    : 'c63794'
        if (i === 15 && j % 4 && edge > 4) c = '9e1b75'
        if (i > 18 && i < 25 && Math.abs(j) < 10 && j % 3) c = '872075'
        if (Math.hypot(i + 6, j) < 12) c = 'c12681'
        if (Math.hypot(i + 6, j) < 10) c = 'ffba27'
        box(x, y, 2, 2, c)
      }
  }
  star(W / 2 - 2, H / 2 + 5, 6, 'fff9ce')
}
function sword(sign) {
  function rect(a, b, w, h, c) {
    for (let j = b; j < b + h; j++)
      for (let i = a; i < a + w; i++) box(W / 2 + sign * (i - j), H / 2 - i - j, 2, 2, c)
  }
  rect(-30, -2, 18, 5, '101839')
  rect(-29, -1, 16, 3, '974347')
  for (let i = -28; i < -16; i += 3) rect(i, -1, 1, 3, amber)
  rect(-32, -3, 5, 7, '161533')
  rect(-31, -2, 4, 5, gold)
  rect(-14, -5, 39, 11, '13214d')
  for (let i = 0; i <= 5; i++) rect(25 + i, -5 + i, 1, 11 - 2 * i, '182951')
  for (let j = -4; j <= 4; j++) {
    rect(
      -14,
      j,
      43 - Math.abs(j),
      1,
      j === 4 || j === 0 ? 'ffffff' : j > 0 ? '91e5ff' : j === -4 ? '5678dd' : 'a39af7',
    )
  }
  rect(-18, -12, 5, 25, '1a1b3e')
  rect(-17, -11, 3, 23, amber)
  rect(-15, -11, 1, 23, shine)
  for (let j of [-13, 9]) {
    rect(-17, j, 6, 5, ink)
    rect(-16, j + 1, 4, 3, gold)
  }
  rect(-19, -4, 8, 9, shadow)
  rect(-18, -3, 6, 7, gold)
  rect(-17, -2, 4, 5, '36e8ff')
  rect(-16, 0, 2, 2, 'ffffff')
}
init(480, 124)
scene(0)
chest(346, 89)
save('jackpot')
for (let i = 1; i <= 3; i++) {
  init(192, 86)
  scene(i)
  if (i === 1) {
    save('flip-bg')
    coin(92, 42, 29, 0.86)
  }
  if (i === 2) tickets()
  if (i === 3) {
    sword(-1)
    sword(1)
  }
  for (const [x, y, r] of [
    [54, 34, 3],
    [135, 22, 2],
    [146, 53, 3],
    [69, 12, 2],
    [65, 62, 2],
    [121, 70, 2],
  ])
    star(x, y, r)
  save(['', 'coin', 'lottery', 'duel'][i])
}
init(64, 64)
coin(29, 31, 29, 0.86)
save('flip-sprite')
init(26, 26)
coin(11, 12, 11, 0.9)
save('token')
