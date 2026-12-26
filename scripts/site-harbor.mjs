// Run with Node 22+ to redraw the desktop wallpaper. Each unit is one pixel.
import { writeFileSync } from 'node:fs'
import { crc32, deflateSync } from 'node:zlib'

const width = 640, height = 250, sea = 161, sun = 108
const pixels = new Uint32Array(width * height)
const { floor, round, min, max, abs, sqrt, exp, sin } = Math
let seed = 1989
function rand() {
  seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0
  return seed / 4294967296
}
const int = (a, b) => a + floor(rand() * (b + 1 - a))
const choose = list => list[int(0, list.length - 1)]
const clamp = t => max(0, min(1, t))

function mix(a, b, t) {
  t = clamp(t)
  const channel = shift => round(((a >> shift) & 255) * (1 - t) + ((b >> shift) & 255) * t)
  return (channel(16) << 16) | (channel(8) << 8) | channel(0)
}

function gradient(stops, p) {
  for (let i = 1; i < stops.length; i++) {
    const [a, top] = stops[i - 1], [b, bottom] = stops[i]
    if (p <= b) return mix(top, bottom, (p - a) / (b - a))
  }
  return stops.at(-1)[1]
}

function dot(x, y, color, opacity = 1) {
  x = round(x)
  y = round(y)
  if (x < 0 || y < 0 || x >= width || y >= height) return
  const i = y * width + x
  pixels[i] = opacity === 1 ? color : mix(pixels[i], color, opacity)
}

function box(x, y, w, h, color, opacity) {
  for (let j = 0; j < h; j++) for (let i = 0; i < w; i++) dot(x + i, y + j, color, opacity)
}

function line(x, y, u, v, color) {
  const count = max(abs(x - u), abs(y - v), 1)
  for (let i = 0; i <= count; i++) dot(x + (u - x) * i / count, y + (v - y) * i / count, color)
}

function disc(x, y, r, color, h = r, opacity) {
  for (let j = -h; j <= h; j++) {
    const dx = round(r * sqrt(1 - (j / h) ** 2))
    box(x - dx, y + j, dx * 2 + 1, 1, color, opacity)
  }
}

function glow(x, y, radius, color, amount) {
  for (let j = -radius; j <= radius; j++) for (let i = -radius; i <= radius; i++) {
    const t = 1 - sqrt(i * i + j * j) / radius
    if (t > 0) dot(x + i, y + j, color, amount * t * t)
  }
}

const sky = [[0, 0x252463], [36, 0x4a429e], [68, 0x955fc9], [102, 0xff7c9f],
  [123, 0xff9673], [145, 0xffcb91], [sea, 0xffdb9e]]
for (let y = 0; y < sea; y++) {
  box(0, y, width, 1, gradient(sky, floor(y / 3) * 3))
}
glow(sun, 128, 187, 0xff8a68, 0.94)
glow(sun, 126, 87, 0xffdc77, 1)
glow(sun, 126, 47, 0xffed96, 0.9)

function star(x, y, color) {
  glow(x, y, 7, color, 0.24)
  box(x, y - 2, 1, 5, color, 0.55)
  box(x - 1, y, 3, 1, color)
  dot(x, y, 0xffffff)
}
for (let i = 0; i < 142; i++) dot(int(0, width), int(6, 82), 0xffebfe, rand() * 0.75 + 0.22)
for (const x of [25, 82, 166, 293, 378, 474, 587]) star(x, int(22, 52), 0xffebb2)

// Billowing cloud silhouettes with a sunlit underside and detached wisps.
function clouds(x, y, w, h, core, edge) {
  const top = Array(w).fill(0)
  for (let i = 0; i < w / 3; i++) {
    const cx = int(0, w - 1), radius = int(3, max(4, round(w * 0.15)))
    const rise = h * min(1, cx / (w * 0.2), (w - cx) / (w * 0.2)) * (0.19 + 0.81 * rand() ** 2)
    for (let j = max(cx - radius, 0); j < min(cx + radius, w); j++) {
      top[j] = max(top[j], rise * (1 - ((j - cx) / radius) ** 2) ** 0.32)
    }
  }
  const drift = int(-3, 3)
  for (let j = 0; j < w; j++) {
    const depth = floor(top[j] * (0.77 + 0.12 * sin(j / 12)) + rand() * 0.7)
    const base = y + round(sin(j / w * 8) * h * 0.045 + drift * j / w)
    for (let k = 0; k < depth; k++) {
      const t = (k / h) ** 0.51 + 0.16 * sin(j / 17) + 0.06 * sin(j / 4)
      const color = mix(edge, core, Math.ceil(t * 4) / 4)
      dot(x + j + round((y - base + k) * 0.42), base - k, color)
    }
  }
  for (let j = 0; j < w / 10; j++) {
    const u = int(-12, w)
    box(x + u, y + drift * u / w + int(-3, 5), int(2, 17), 1, edge, rand() * 0.6 + 0.35)
  }
}
for (const [x, y, w, h] of [[-60,61,136,35],[114,48,143,17],[310,60,182,32],[562,50,154,26]]) {
  clouds(x, y, w, h, 0x423790, 0xf68bce)
}
for (const [x, y, w, h] of [[-50,96,138,26],[63,79,67,5],[136,95,156,28],[251,77,102,12],
  [323,104,121,22],[433,90,74,7],[532,99,168,39]]) {
  clouds(x, y, w, h, 0xa1459a, 0xffb79d)
}
disc(sun, 126, 21, 0xfff9cd)
for (const [x, y, w, h] of [[-65,122,142,18],[111,128,127,11],[195,119,150,22],
  [378,131,129,19],[507,117,129,9],[589,130,86,17]]) {
  clouds(x, y, w, h, 0xdb6896, 0xffc68a)
}
for (const [x, y, w] of [[52,117,32],[81,118,11],[119,132,31],[112,134,36],[40,138,61],[66,141,37]]) {
  box(x, y, w, 1, 0xffc282)
}

function profile(knots, x) {
  for (let j = 1; j < knots.length; j++) {
    const [a, top] = knots[j - 1], [b, bottom] = knots[j]
    if (x <= b) return top + (bottom - top) * (x - a) / (b - a)
  }
  return knots.at(-1)[1]
}

function ridge(knots, high, low, scale, trees = 0) {
  let noise = 0
  for (let x = knots[0][0]; x <= knots.at(-1)[0]; x++) {
    noise = noise * 0.83 + (rand() - 0.5) * scale
    const peak = round(profile(knots, x) + noise)
    const t = (profile(knots, x + 3) - profile(knots, x - 2)) * (x < sun ? 1 : -1)
    for (let y = peak; y < sea; y++) {
      const c = mix(high, low, round(7 * (y - peak) / (sea - peak + 8)) / 7)
      dot(x, y, mix(c, 0xffb395, t > 1 && y < peak + 7 ? 0.11 : 0))
    }
    if (trees && rand() > 0.68) {
      const h = int(1, trees)
      box(x, peak - h, 1, h, high)
      if (h > 4) box(x - 1, peak - h + 3, 3, h - 2, high)
    }
  }
}
ridge([[0,119],[38,133],[51,130],[79,143],[95,141],[116,148],[151,140],[164,129],[181,133],[223,115],
  [304,142],[384,124],[400,134],[436,117],[489,140],[518,117],[628,120],[639,117]], 0xb0649e, 0xffac8a, 2)
ridge([[0,109],[24,118],[34,129],[45,128],[54,135],[72,139],[96,154],[117,161],[155,148],[192,144],[219,126],
  [269,139],[349,128],[403,150],[432,137],[451,141],[477,125],[503,134],[578,106],[597,116],[639,100]], 0x79539f, 0xcf77a0, 2)
ridge([[0,126],[22,136],[37,137],[54,150],[92,161]], 0x514392, 0x955097, 1.5, 4)
ridge([[134,161],[164,153],[178,154],[214,139],[256,152],[279,144],[380,162],[434,152],[456,153],
  [490,136],[539,137],[598,122],[612,129],[639,109]], 0x564495, 0x9d5699, 1.3, 3)
ridge([[0,133],[37,149],[70,161]], 0x372f77, 0x603e8d, 1, 7)
ridge([[367,163],[427,157],[478,143],[593,135],[639,110]], 0x42377c, 0x664a98, 1.4, 7)

const ocean = [[sea, 0xd97aaf], [169, 0x9762b6], [186, 0x6655b5], [209, 0x403f93], [249, 0x202660]]
for (let y = sea; y < height; y++) {
  const d = y - sea
  const base = gradient(ocean, floor(y / 2) * 2)
  for (let x = 0; x < width; x++) {
    const light = exp(-abs(x - sun) / (48 + d * 0.3)) * (1 - d / 110)
    dot(x, y, mix(base, 0xff9d79, light))
  }
  for (let j = 0; j < 46; j++) {
    const x = int(0, width)
    const color = choose([0x222463, 0x342f81, 0x998bed, 0xffb3bc])
    box(x, y, int(1, 13 + d / 7), 1, color, rand() * 0.36)
  }
  for (let j = 0; j < 6; j++) {
    const x = sun + round((rand() + rand() - 1) * (54 + d * 0.42))
    const color = abs(x - sun) < 14 + rand() * 10 ? 0xffed98 : 0xff8a82
    if (rand() > d / 118) box(x - 5, y, int(2, 19), 1, color, 1 - d / 151)
  }
}
for (const [x, y] of [[86,176],[124,186],[69,196],[108,214],[145,229],[398,204],[441,188],[563,237]]) {
  star(x, y, 0xffdf9a)
}

function pine(x, y, h, shade, light) {
  const w = h * (0.12 + rand() * 0.065)
  box(x, y - h, h >= 38 ? 2 : 1, h, shade)
  for (let j = 2; j < h * 0.9; j++) {
    const r = round((0.55 + rand() * 0.7) * w * (j / h) ** 0.75)
    for (let i = -r; i <= r; i++) {
      const yp = y - h + j + abs(i) * 0.68 + int(-1, 1)
      box(x + i, yp, 1, int(1, 3), shade)
      if ((x > sun ? i : -i) <= -r && rand() > 0.36) dot(x + i, yp, light)
    }
  }
}

function rocks(knots, deep, surface, glint) {
  for (let x = knots[0][0]; x < knots.at(-1)[0]; x++) {
    const y = round(profile(knots, x))
    box(x, y, 1, height - y, deep)
    const h = int(3, 10)
    box(x, y, 1, h, surface)
    if (rand() > 0.4) box(x, y - 1, int(1, 4), 1, glint)
  }
  for (let j = 0; j < 120; j++) {
    const x = int(knots[0][0], knots.at(-1)[0])
    const y = profile(knots, x) + int(4, 38)
    const w = int(1, 7)
    box(x, y, w, int(2, 10), choose([deep, surface, mix(surface, deep, 0.64)]))
    if (rand() > 0.74) box(x, y, w, 1, glint, 0.4)
  }
}

// Headland, before the lantern and the keeper's house.
const headland = [[451,195],[459,186],[472,182],[476,168],[492,165],[502,150],[538,147],
  [562,154],[599,150],[620,139],[640,138]]
for (let i = 0; i < 75; i++) {
  const x = int(477,639)
  pine(x, profile(headland,x) + 1, int(10, x < 547 ? 23 : 47), 0x2d2965, 0x9f5583)
}
rocks(headland, 0x1d1b49, 0x38235b, 0xd86578)
for (let i = 0; i < 38; i++) {
  const x = int(464,638)
  const y = profile(headland,x) - 2
  disc(x, y, int(3, 10), choose([0x863866, 0x34265a, 0x56306a]), int(2, 5))
  box(x - 4, y - 3, 4, 1, 0xea6f66)
}

function windowLight(x, y, w = 3, h = 4) {
  box(x - 1, y - 1, w + 2, h + 2, 0x321f4d)
  box(x, y, w, h, 0xff8e47)
  box(x, y, w, h - 1, 0xffdf7c)
  glow(x + 1, y + 1, 9, 0xff9232, 0.38)
}

function cottage(x, y, size) {
  const w = size * 2
  box(x, y - size, w, size, 0x77405d)
  box(x + 2, y - size, size - 2, size, 0xf99670)
  box(x + w - 5, y - size * 2 + 1, 3, size, 0x46204a)
  for (let i = 0; i < size; i++) {
    const l = round(i * 0.65)
    const cx = x + round(size * 0.55)
    box(cx - l, y - 2 * size + i, size + l * 2 + 1, 1, 0x41244f)
    box(cx + l + 1, y - 2 * size + i, size - 2, 1, choose([0xbf394d,0x99314e]))
    if (l > 1) box(cx - l + 2, y - 2 * size + i, 2 * l - 3, 1, 0xffac76)
    dot(cx - l, y - 2 * size + i, 0xff8b58)
  }
  box(x, y - size, w, 2, 0x50234a)
  box(x + 3, y - size + 2, 4, size - 2, 0x49244e)
  windowLight(x + 4, y - size + 3, 2, 3)
  for (let i = size + 1; i < w - 1; i += 5) windowLight(x + i, y - size + 3, 2, 4)
}
cottage(576, 149, 9)
cottage(548, 153, 12)

// The light cone fades as the beam crosses the bay.
for (let i = 0; i < 125; i++) {
  const h = 3 + floor(i * 0.17)
  box(527 - i, 62 - h, 1, h * 2, 0xffeda2, ((125 - i) / 125) ** 1.25 * 0.84)
}
for (let y = 76; y < 150; y++) {
  const r = 9 + floor((y - 76) / 12)
  const red = floor((y - 79) / 14) % 2 === 0
  const colors = red ? [0x512049,0xff784d,0xdf3547,0xa41f44,0x722044] : [0x512049,0xffedaf,0xffc19b,0xcd8296,0x8e5885]
  box(527 - r, y, 2 * r + 1, 1, colors[0])
  for (let i = 1 - r; i < r; i++) dot(527 + i, y, colors[i < -r * 0.6 ? 1 : i < 1 ? 2 : i < r * 0.6 ? 3 : 4])
}
box(511, 146, 33, 5, 0x35204a)
box(511, 146, 31, 1, 0x71304f)
for (const y of [86,101,115,129]) windowLight(529, y, 3, 6)
box(519, 136, 8, 11, 0x422047)
windowLight(521,137,4,5)
box(518, 55, 19, 18, 0x271837)
box(520, 56, 15, 13, 0xfca046)
box(521, 57, 12, 10, 0xffed7d)
for (const x of [523,531]) box(x, 56, 1, 14, 0x9e4735)
box(513, 72, 29, 4, 0x231440)
box(515, 76, 25, 2, 0x512046)
box(513, 66, 29, 1, 0x361c46)
for (let x = 513; x <= 541; x += 4) box(x, 66, 1, 6, 0x32183f)
box(511, 72, 31, 1, 0xd65f52)
box(527, 38, 1, 12, 0x1e133c)
for (let j = 0; j < 9; j++) {
  const r = round(j * 1.3)
  box(527 - r, 46 + j, 2 * r + 1, 1, 0x2a163e)
  box(527 - r + 1, 46 + j, r, 1, 0xd44048)
  dot(527 - r, 46 + j, 0xff9556)
}
for (let i = 0; i < 13; i++) box(528 + i, 39 + sin(i / 2), 1, 5 - i / 3, 0xff5151)
glow(526,62,27,0xffb536,0.65)
glow(526,62,12,0xffef6b,0.9)
disc(526,62,4,0xfffcd3)
box(511,62,33,1,0xffef87,0.22)
glow(525,62,24,0xffb73c,0.25)
cottage(492, 161, 11)
for (const [x,h] of [[602,39],[613,57],[622,45],[632,75],[642,53],[539,22],[548,16],[481,18]]) {
  pine(x, profile(headland,x) + 6, h, 0x1b1a46, 0xab4765)
}

// Water below the bluff.
for (let x = 422; x < 640; x++) {
  const y = round(193 + (x - 450) * 0.086 + 2 * sin(x / 8) + rand())
  for (let j = y; j < height; j++) {
    const i = j - y
    const light = clamp(1 - abs(x - 527 + 8 * sin(j * 78)) / 16)
    const c = mix(pixels[j * width + x], gradient(ocean,j), (x - 422) / 25)
    dot(x, j, mix(mix(c, 0x191844, (1 - i / 36) * clamp((x - 422) / 25)), 0xff7654, light * 0.47))
  }
}
for (let i = 0; i < 270; i++) {
  const x = int(422,640)
  box(x, int(202,249), int(2,16), 1, choose([0x1c1649,0x927dea]),rand() * 0.5)
}
for (let i = 0; i < 62; i++) {
  const x = choose([526,552,485]) + int(-9,9)
  box(x, int(199,240), int(1,8), 1, choose([0xff985b,0xff6171]), rand() * 0.89)
}
for (let x = 422; x < 496; x += 12) {
  box(x, 183, 3, 16, 0x211840)
  box(x, 183, 3, 1, 0xff9676)
  box(x, 199, 3, 5, 0x221b45,0.44)
}
box(419,187,78,4,0x1f1437)
box(419,187,78,1,0xd86062)
for (const x of [425,469]) {
  box(x,173,2,14,0x211333)
  windowLight(x,173,2,3)
  glow(x,174,10,0xff8a36,0.49)
}

// Sloop running before the wind.
box(152, 145, 1, 38, 0x321f46)
for (let i = 0; i < 30; i++) {
  const w = Math.ceil(i ** 0.83)
  box(151 - w, 149 + i, w, 1, i < 25 ? 0xffefb5 : 0xffac76)
  box(151 - w, 149 + i, 2, 1, 0xffbb7b)
  if (i > 6) box(154,149 + i,round((i - 5) * 0.44),1,0xff7660)
}
box(153,145,5,2,0xfe4850)
for (let i = 0; i < 6; i++) box(133 + i,181 + i, 36 - 2 * i,1,i === 0 ? 0xffac70 : 0x2d1f4d)
for (let i = 0; i < 23; i++) box(int(134,159),int(187,203),int(2,10),1,choose([0xff8461,0xffdf8d,0x231752]),0.5)
for (const [x,y] of [[48,93],[59,88],[66,96],[170,110],[185,105],[463,91],[454,97]]) {
  line(x - 3, y - 1, x, y + 1, 0x52315e)
  line(x, y + 1, x + 3, y - 1, 0x52315e)
}

const west = [[0,166],[16,171],[37,181],[51,194],[73,199],[79,207],[106,220],[126,244],[157,251]]
for (let x = 0; x < 67; x += int(3,8)) pine(x, profile(west,x),int(17,48) - x * 0.22,0x332466,0xea6e74)
rocks(west,0x1c1742,0x402257,0x9e4068)
for (const [x,h] of [[2,89],[17,65],[24,54],[38,58],[53,25],[62,29],[84,20]]) {
  pine(x, profile(west,x) + 10, h, 0x151639,0x913563)
}
rocks([[514,251],[555,242],[583,222],[609,217],[622,196],[639,189]],0x110f31,0x2d1a4a,0x853463)
for (const [x,h] of [[594,37],[606,24],[621,59],[637,65],[7,72],[33,39],[65,18]]) {
  pine(x, 240, h, 0x100e30,0x52215c)
}


function boulder(x, y, w, h, color, side, top) {
  const skew = int(-2, 4)
  const facet = 0.15 + (x % 11) * 0.02
  for (let i = 0; i < h; i++) {
    const t = i / h
    const l = round(x - w * (0.29 + t * 0.2) + skew * t)
    const r = round(x + w * (0.28 + t * 0.23) + skew * t)
    box(l, y + i, r - l, 1, color)
    if (i < h - 2) box(l, y + i, round(w * (facet - t * 0.14)), 1, side)
    if (i === 0) box(l, y + i, round(w * facet), 1, top)
  }
}
for (const [x,y,w,h] of [[420,200,11,4],[452,193,12,6],[460,190,20,11],[477,184,20,13],
  [491,182,24,16],[481,191,25,11],[512,176,26,19],[521,188,30,14],[547,185,24,16],[559,172,26,14],
  [570,181,24,18],[585,185,15,12],[600,183,34,19],[590,196,40,9],[455,199,18,4],
  [89,214,11,6],[104,221,17,7],[139,235,17,7],[148,240,26,6],[166,245,11,3],[547,231,15,6]]) {
  boulder(x,y,w,h,0x1a1842,0x302357,0x764175)
  if (y + h > 199) box(x - w / 2 - 2,y + h,w + 2,1,0xa794ed,0.65)
}
for (let i = 0; i < 145; i++) {
  const x = int(439,602)
  box(x, int(197,210), int(2,8),1,choose([0xa794ed,0x251547,0x170d38]),rand() * 0.45)
}
for (let i = 0; i < 75; i++) {
  const x = int(476, 639)
  const y = profile(headland,x) + int(1, 13)
  box(x,y,int(1,5),1,choose([0xdd654b,0x7d3b6b,0xa74867,0x543977]))
}
for (let i = 0; i < 145; i++) {
  const x = int(0, 130)
  const y = profile(west, x) + int(4, 17)
  box(x, y, int(1,5), 1, choose([0x5d346b,0x763564,0x221546,0x1b193c]))
}
for (const [x,y] of [[5,224],[20,212],[39,232],[60,224],[95,244],[571,245],[607,231],[626,218]]) {
  for (let i = 0; i < 15; i++) {
    const u = x + int(-11,11)
    const v = y + int(-4,8)
    line(u,v,u - int(1,5),v + int(4,9),0x241d49)
    box(u,v,int(1,3),1,choose([0xae3858,0x923674,0xed5864,0xfd9262]))
  }
}
for (const [x,y] of [[50,196],[19,177],[475,177],[474,181],[568,167],[584,166],[86,233],[599,236],[612,229]]) {
  glow(x,y,5,0xff9443,0.34)
  dot(x,y,0xffdd8f)
}
function word(value) {
  const bytes = Buffer.alloc(4)
  bytes.writeUInt32BE(value)
  return bytes
}
function chunk(type, data) {
  const contents = Buffer.concat([Buffer.from(type), data])
  return Buffer.concat([word(data.length), contents, word(crc32(contents))])
}
function render(scale = 1) {
  const w = width * scale, h = height * scale
  const head = Buffer.concat([word(w), word(h), Buffer.from([8,2,0,0,0])])
  const rows = Buffer.alloc(h * (w * 3 + 1))
  for (let y = 0; y < h; y++) for (let x = 0; x < w; x++) {
    rows.writeUIntBE(pixels[floor(y / scale) * width + floor(x / scale)], y * (w * 3 + 1) + x * 3 + 1, 3)
  }
  return Buffer.concat([Buffer.from('89504e470d0a1a0a','hex'),chunk('IHDR', head),
    chunk('IDAT',deflateSync(rows,{level:9})),chunk('IEND',Buffer.alloc(0))])
}
writeFileSync(new URL('../site/media/harbor.png', import.meta.url), render())
