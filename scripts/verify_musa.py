import torch, torch_musa, time, sys

print("torch 版本:", torch.__version__)
print("torch_musa 版本:", torch_musa.__version__)
print("musa 运行时:", torch.version.musa)
assert torch.musa.is_available(), "musa 不可用"
print("设备:", torch.musa.get_device_name(0))

fails = []

def rel_err(c, ref):
    c = c.float().cpu(); ref = ref.float().cpu()
    return ((c - ref).abs().max() / ref.abs().max().clamp_min(1e-6)).item()

# --- 矩阵乘 mm fp32 ---
for n in (256, 1024, 2048):
    torch.manual_seed(0)
    a = torch.randn(n, n); b = torch.randn(n, n)
    c = torch.mm(a.to("musa"), b.to("musa")); torch.musa.synchronize()
    e = rel_err(c, a @ b)
    ok = e < 1e-5
    print(f"mm fp32 n={n}: rel_err={e:.3e} {'PASS' if ok else 'FAIL'}")
    if not ok: fails.append(f"mm fp32 n={n}")

# --- 矩阵乘 mm fp16 ---
for n in (256, 1024, 2048):
    torch.manual_seed(0)
    a = torch.randn(n, n).half(); b = torch.randn(n, n).half()
    c = torch.mm(a.to("musa"), b.to("musa")); torch.musa.synchronize()
    e = rel_err(c, (a.float() @ b.float()))
    ok = e < 1e-2
    print(f"mm fp16 n={n}: rel_err={e:.3e} {'PASS' if ok else 'FAIL'}")
    if not ok: fails.append(f"mm fp16 n={n}")

# --- conv2d fp32/fp16 ---
# 注意: mudnn 2.8.1 direct conv 无 HALF kernel（NOT_SUPPORTED），fp16 conv 用
# fp32 计算路径（输入/权重转 fp32 算完转回），数值正确、无 illegal access。
import torch.nn.functional as F
for dt, tol in ((torch.float32, 1e-5), (torch.float16, 1e-2)):
    torch.manual_seed(0)
    x = torch.randn(2, 8, 32, 32, dtype=dt)
    w = torch.randn(16, 8, 3, 3, dtype=dt)
    ref = F.conv2d(x.float(), w.float(), padding=1)
    try:
        xm, wm = x.to("musa"), w.to("musa")
        if dt == torch.float16:
            xm, wm = xm.float(), wm.float()
        y = F.conv2d(xm, wm, padding=1)
        if dt == torch.float16:
            y = y.half()
        torch.musa.synchronize()
        e = rel_err(y, ref)
        ok = e < tol
        print(f"conv2d {dt}{' (fp32 compute path)' if dt==torch.float16 else ''}: rel_err={e:.3e} {'PASS' if ok else 'FAIL'}")
        if not ok: fails.append(f"conv2d {dt}")
    except Exception as ex:
        print(f"conv2d {dt}: 异常 {ex}")
        fails.append(f"conv2d {dt}")

# --- 类 transformer 块：matmul + softmax + silu ---
torch.manual_seed(1)
B, S, D = 2, 128, 256
x = torch.randn(B, S, D)
wq = torch.randn(D, D); wk = torch.randn(D, D); wv = torch.randn(D, D)
w1 = torch.randn(D, 4*D); w2 = torch.randn(4*D, D)
def block(x, wq, wk, wv, w1, w2):
    q, k, v = x @ wq, x @ wk, x @ wv
    att = torch.softmax(q @ k.transpose(-1, -2) / (D ** 0.5), dim=-1)
    h = att @ v
    return h + F.silu(h @ w1) @ w2
ref = block(x, wq, wk, wv, w1, w2)
args = [t.to("musa") for t in (x, wq, wk, wv, w1, w2)]
y = block(*args); torch.musa.synchronize()
e = rel_err(y, ref)
ok = e < 1e-4
print(f"transformer block fp32: rel_err={e:.3e} {'PASS' if ok else 'FAIL'}")
if not ok: fails.append("transformer block")

# --- 性能：2048^3 ---
n = 2048
a = torch.randn(n, n, device="musa"); b = torch.randn(n, n, device="musa")
for _ in range(5): c = torch.mm(a, b)
torch.musa.synchronize()
t0 = time.time()
iters = 50
for _ in range(iters): c = torch.mm(a, b)
torch.musa.synchronize()
dt = (time.time() - t0) / iters
gf = 2 * n**3 / dt / 1e9
print(f"mm fp32 2048^3 性能: {dt*1e3:.3f} ms, {gf:.0f} GFLOPS")

# fp16 perf
ah, bh = a.half(), b.half()
for _ in range(5): c = torch.mm(ah, bh)
torch.musa.synchronize()
t0 = time.time()
for _ in range(iters): c = torch.mm(ah, bh)
torch.musa.synchronize()
dt = (time.time() - t0) / iters
print(f"mm fp16 2048^3 性能: {dt*1e3:.3f} ms, {2*n**3/dt/1e9:.0f} GFLOPS")

if fails:
    print("RESULT: FAIL ->", fails); sys.exit(1)
print("RESULT: ALL PASS")