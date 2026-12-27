import struct, sys, zlib
W = 1024
def px(x, y):
    t = (x + y) / (2 * W)
    r = int(26 + (115 - 26) * t); g = int(115 + (64 - 115) * t); b = int(255 + (242 - 255) * t)
    dx = x - 512
    arrow = (abs(dx) < 58 and 215 < y < 520) or (abs(dx) < (y - 460) * 0.95 and 460 < y < 600)
    tray = (262 < x < 762 and 720 < y < 800) or (262 < x < 332 and 640 < y < 800) or (692 < x < 762 and 640 < y < 800)
    return b'\xff\xff\xff' if (arrow or tray) else bytes((r, g, b))
rows = []
for y in range(W):
    rows.append(b'\x00' + b''.join(px(x, y) for x in range(W)))
raw = b''.join(rows)
def chunk(t, d):
    return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', W, W, 8, 2, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
open(sys.argv[1], 'wb').write(png)
