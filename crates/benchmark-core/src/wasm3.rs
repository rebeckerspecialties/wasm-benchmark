//! Hand-written FFI bindings + thin runner for wasm3 — a pure C
//! interpreter (no JIT, no AOT, no MAP_JIT — App-Store-eligible the
//! same way Pulley and WAMR are).
//!
//! Built and linked by [`build.rs`] from
//! `wasm3/build-<triple>/libm3.a` (produced by
//! `scripts/build-wasm3.sh`). Only the core 11 sources are compiled in —
//! WASI / uvwasi / meta-wasi / tracer are omitted, since our workloads
//! are wasm32-unknown-unknown and don't use them; including them would
//! pull unresolved syscall symbols into the app link.
//!
//! Feature coverage:
//! * `return_call` / `return_call_indirect` — yes (compiled in via
//!   `m3_compile.c`'s op table).
//! * SIMD (`v128`) — **no**. `matmul_simd` and `matmul_fma` load-fail
//!   on wasm3; the runner surfaces the wasm3 error string and the
//!   workload row reports ERROR. Treat as data.
//! * Wasm exceptions — no. `graphql-validation (Porffor)` load-fails.
//! * WASI — not linked. `sqlite3.wasm` load-fails (missing imports).

use std::os::raw::{c_char, c_uint, c_void};
use std::sync::Once;
use std::time::{Duration, Instant};

use anyhow::{anyhow, Context, Result};

use crate::RunReport;

// Opaque wasm3 types. The headers declare them as `struct M3* / IM3*`
// but we only ever pass them around as pointers.
#[allow(non_camel_case_types)]
type IM3Environment = *mut c_void;
#[allow(non_camel_case_types)]
type IM3Runtime = *mut c_void;
#[allow(non_camel_case_types)]
type IM3Module = *mut c_void;
#[allow(non_camel_case_types)]
type IM3Function = *mut c_void;
#[allow(non_camel_case_types)]
type M3Result = *const c_char;

extern "C" {
    fn m3_NewEnvironment() -> IM3Environment;
    fn m3_FreeEnvironment(env: IM3Environment);
    fn m3_NewRuntime(env: IM3Environment, stack_bytes: c_uint, userdata: *mut c_void) -> IM3Runtime;
    fn m3_FreeRuntime(runtime: IM3Runtime);
    fn m3_ParseModule(
        env: IM3Environment,
        out_module: *mut IM3Module,
        wasm_bytes: *const u8,
        n_bytes: c_uint,
    ) -> M3Result;
    fn m3_FreeModule(module: IM3Module);
    fn m3_LoadModule(runtime: IM3Runtime, module: IM3Module) -> M3Result;
    fn m3_FindFunction(
        out_function: *mut IM3Function,
        runtime: IM3Runtime,
        function_name: *const c_char,
    ) -> M3Result;
    fn m3_Call(
        function: IM3Function,
        argc: c_uint,
        argv: *const *const c_void,
    ) -> M3Result;
    fn m3_GetResults(
        function: IM3Function,
        retc: c_uint,
        retptrs: *const *mut c_void,
    ) -> M3Result;
}

// wasm3 returns errors as static C string pointers; NULL = success.
fn m3_ok(r: M3Result) -> Result<(), String> {
    if r.is_null() {
        Ok(())
    } else {
        let msg = unsafe { std::ffi::CStr::from_ptr(r) }
            .to_string_lossy()
            .into_owned();
        Err(msg)
    }
}

static INIT: Once = Once::new();
static mut INIT_OK: bool = false;

/// One-shot wasm3 init. Currently a no-op (wasm3 has no
/// process-global state to set up — unlike WAMR's stack-guard pages),
/// but we keep the same `init() -> Result<()>` shape so the Swift app
/// can call it symmetrically.
pub fn init() -> Result<()> {
    INIT.call_once(|| {
        unsafe {
            INIT_OK = true;
        }
    });
    Ok(())
}

/// Default stack budget for a wasm3 runtime. wasm3 splits this between
/// its operand stack and the call stack — 256 KiB is comfortably above
/// what our deepest workload (xmrsplayer's per-tick effect pipeline)
/// has needed in practice.
const WASM3_STACK_BYTES: c_uint = 256 * 1024;

pub fn run_workload_wasm3_iters(
    wasm_bytes: &[u8],
    fn_name: &str,
    arg: i32,
    iters: u32,
) -> Result<RunReport> {
    init()?;

    let load_start = Instant::now();

    let env: IM3Environment = unsafe { m3_NewEnvironment() };
    if env.is_null() {
        return Err(anyhow!("m3_NewEnvironment returned NULL"));
    }
    // Owns env across the call; freed on every exit path below.
    struct EnvGuard(IM3Environment);
    impl Drop for EnvGuard {
        fn drop(&mut self) {
            unsafe { m3_FreeEnvironment(self.0) };
        }
    }
    let _env_guard = EnvGuard(env);

    let runtime: IM3Runtime =
        unsafe { m3_NewRuntime(env, WASM3_STACK_BYTES, std::ptr::null_mut()) };
    if runtime.is_null() {
        return Err(anyhow!("m3_NewRuntime returned NULL"));
    }
    struct RuntimeGuard(IM3Runtime);
    impl Drop for RuntimeGuard {
        fn drop(&mut self) {
            unsafe { m3_FreeRuntime(self.0) };
        }
    }
    let _runtime_guard = RuntimeGuard(runtime);

    // wasm3 requires the wasm bytes to outlive the module — see the
    // comment on `m3_ParseModule` in wasm3.h. We hand it our owned copy
    // and keep it alive for the rest of this function.
    let bytes_owned = wasm_bytes.to_vec();
    let mut module: IM3Module = std::ptr::null_mut();
    m3_ok(unsafe {
        m3_ParseModule(
            env,
            &mut module as *mut IM3Module,
            bytes_owned.as_ptr(),
            bytes_owned.len() as c_uint,
        )
    })
    .map_err(|e| anyhow!("wasm3 m3_ParseModule failed: {e}"))?;
    if module.is_null() {
        return Err(anyhow!("m3_ParseModule returned NULL module"));
    }

    // m3_LoadModule transfers ownership of `module` to the runtime on
    // success, so we only free it ourselves if the load fails.
    if let Err(e) = m3_ok(unsafe { m3_LoadModule(runtime, module) }) {
        unsafe { m3_FreeModule(module) };
        return Err(anyhow!("wasm3 m3_LoadModule failed: {e}"));
    }

    let cname = std::ffi::CString::new(fn_name)?;
    let mut func: IM3Function = std::ptr::null_mut();
    m3_ok(unsafe {
        m3_FindFunction(&mut func as *mut IM3Function, runtime, cname.as_ptr())
    })
    .map_err(|e| anyhow!("wasm3 m3_FindFunction({fn_name}) failed: {e}"))?;
    if func.is_null() {
        return Err(anyhow!("export `{fn_name}` not found"));
    }

    let load_time = load_start.elapsed();

    // wasm3's m3_Call takes argv as an array of `const void *`, each
    // pointing at the actual argument. For a single i32 arg the
    // argv pattern is `[&arg]`.
    let call = |arg: i32| -> Result<i32> {
        let arg_owned: i32 = arg;
        let argv: [*const c_void; 1] = [&arg_owned as *const i32 as *const c_void];
        m3_ok(unsafe { m3_Call(func, 1, argv.as_ptr()) })
            .map_err(|e| anyhow!("wasm3 m3_Call trap: {e}"))?;
        let mut ret: i32 = 0;
        let retptrs: [*mut c_void; 1] = [&mut ret as *mut i32 as *mut c_void];
        m3_ok(unsafe { m3_GetResults(func, 1, retptrs.as_ptr()) })
            .map_err(|e| anyhow!("wasm3 m3_GetResults failed: {e}"))?;
        Ok(ret)
    };

    // Two warmups — same rationale as the Pulley / WAMR runners.
    let mut result = call(arg).context("wasm3 init-warmup call failed")?;
    let warm_start = Instant::now();
    result = call(arg).context("wasm3 steady-warmup call failed")?;
    let warm = warm_start.elapsed();
    let n = if iters == 0 {
        crate::pick_iters(warm, Duration::from_millis(200))
    } else {
        iters
    };

    let window = crate::Window::start();

    let mut samples: Vec<u64> = Vec::with_capacity(n as usize);
    for _ in 0..n {
        let it_start = Instant::now();
        result = call(arg)?;
        samples.push(it_start.elapsed().as_nanos() as u64);
    }

    // bytes_owned + module/runtime/env are released by the guards
    // dropping in reverse order at end of scope.
    let _ = bytes_owned;

    Ok(window.finish(result, n, load_time, samples))
}

pub fn run_workload_wasm3(wasm_bytes: &[u8], fn_name: &str, arg: i32) -> Result<RunReport> {
    run_workload_wasm3_iters(wasm_bytes, fn_name, arg, 0)
}

/// `Shape::InstantiateEach` on wasm3. A parsed `IM3Module` belongs to the
/// runtime it is loaded into and is freed with it, so wasm3 has no
/// instantiate step that can be repeated on its own: every sample parses
/// the bytes into a fresh runtime, loads (instantiates) it, looks up the
/// function (wasm3 compiles lazily, so this compiles it) and calls it. The
/// runtime is freed after the clock stops.
pub fn run_instantiate_each_wasm3(wasm_bytes: &[u8], fn_name: &str, arg: i32) -> Result<RunReport> {
    init()?;
    let load_start = Instant::now();
    let env: IM3Environment = unsafe { m3_NewEnvironment() };
    if env.is_null() {
        return Err(anyhow!("m3_NewEnvironment returned NULL"));
    }
    struct EnvGuard(IM3Environment);
    impl Drop for EnvGuard {
        fn drop(&mut self) {
            unsafe { m3_FreeEnvironment(self.0) };
        }
    }
    let _env_guard = EnvGuard(env);
    let bytes_owned = wasm_bytes.to_vec();
    let cname = std::ffi::CString::new(fn_name)?;
    let load_time = load_start.elapsed();

    crate::measure_samples(load_time, || {
        let t = Instant::now();
        let runtime: IM3Runtime =
            unsafe { m3_NewRuntime(env, WASM3_STACK_BYTES, std::ptr::null_mut()) };
        if runtime.is_null() {
            return Err(anyhow!("m3_NewRuntime returned NULL"));
        }
        struct RuntimeGuard(IM3Runtime);
        impl Drop for RuntimeGuard {
            fn drop(&mut self) {
                unsafe { m3_FreeRuntime(self.0) };
            }
        }
        let runtime_guard = RuntimeGuard(runtime);
        let mut module: IM3Module = std::ptr::null_mut();
        m3_ok(unsafe {
            m3_ParseModule(env, &mut module, bytes_owned.as_ptr(), bytes_owned.len() as c_uint)
        })
        .map_err(|e| anyhow!("wasm3 m3_ParseModule failed: {e}"))?;
        if let Err(e) = m3_ok(unsafe { m3_LoadModule(runtime, module) }) {
            unsafe { m3_FreeModule(module) };
            return Err(anyhow!("wasm3 m3_LoadModule failed: {e}"));
        }
        let mut func: IM3Function = std::ptr::null_mut();
        m3_ok(unsafe { m3_FindFunction(&mut func, runtime, cname.as_ptr()) })
            .map_err(|e| anyhow!("wasm3 m3_FindFunction({fn_name}) failed: {e}"))?;
        let arg_owned: i32 = arg;
        let argv: [*const c_void; 1] = [&arg_owned as *const i32 as *const c_void];
        m3_ok(unsafe { m3_Call(func, 1, argv.as_ptr()) })
            .map_err(|e| anyhow!("wasm3 m3_Call trap: {e}"))?;
        let mut ret: i32 = 0;
        let retptrs: [*mut c_void; 1] = [&mut ret as *mut i32 as *mut c_void];
        m3_ok(unsafe { m3_GetResults(func, 1, retptrs.as_ptr()) })
            .map_err(|e| anyhow!("wasm3 m3_GetResults failed: {e}"))?;
        let elapsed = t.elapsed();
        drop(runtime_guard);
        Ok((elapsed, ret))
    })
}

// --- femtovg E2E guest binding -------------------------------------------

#[cfg(feature = "femtovg-e2e")]
mod femtovg_binding {
    use super::*;
    use crate::femtovg_e2e as e2e;

    type M3RawCall =
        unsafe extern "C" fn(runtime: IM3Runtime, ctx: *mut c_void, sp: *mut u64, mem: *mut c_void) -> *const c_void;

    extern "C" {
        fn m3_LinkRawFunction(
            module: IM3Module,
            module_name: *const c_char,
            function_name: *const c_char,
            signature: *const c_char,
            function: M3RawCall,
        ) -> M3Result;
        fn m3_GetMemorySizeAt(memory: *const c_void) -> usize;
    }

    /// Raw-call convention: return slots first, then one 64-bit slot per
    /// argument (i32 in the low half).
    unsafe fn arg(sp: *mut u64, i: usize) -> i32 {
        *(sp.add(i) as *const u32) as i32
    }

    /// The caller's memory: a raw call gets its base as `_mem` (v0.9.1
    /// looks a memory up by module, not by runtime).
    unsafe fn memory<'a>(mem: *mut c_void) -> &'a [u8] {
        if mem.is_null() {
            &[]
        } else {
            std::slice::from_raw_parts(mem as *const u8, m3_GetMemorySizeAt(mem))
        }
    }

    unsafe extern "C" fn set_size(_rt: IM3Runtime, _c: *mut c_void, sp: *mut u64, _m: *mut c_void) -> *const c_void {
        e2e::host_set_size(arg(sp, 0), arg(sp, 1), arg(sp, 2));
        std::ptr::null()
    }
    unsafe extern "C" fn image_alloc(_rt: IM3Runtime, _c: *mut c_void, sp: *mut u64, _m: *mut c_void) -> *const c_void {
        *(sp as *mut i32) = e2e::host_image_alloc(arg(sp, 1), arg(sp, 2), arg(sp, 3), arg(sp, 4));
        std::ptr::null()
    }
    unsafe extern "C" fn image_update(_rt: IM3Runtime, _c: *mut c_void, sp: *mut u64, m: *mut c_void) -> *const c_void {
        let a = |i| arg(sp, i);
        let r = match e2e::guest_span(memory(m), a(7), a(8).max(0) as usize) {
            Some(data) => e2e::host_image_update(a(1), a(2), a(3), a(4), a(5), a(6), data),
            None => -1,
        };
        *(sp as *mut i32) = r;
        std::ptr::null()
    }
    unsafe extern "C" fn image_delete(_rt: IM3Runtime, _c: *mut c_void, sp: *mut u64, _m: *mut c_void) -> *const c_void {
        e2e::host_image_delete(arg(sp, 0));
        std::ptr::null()
    }
    unsafe extern "C" fn render(_rt: IM3Runtime, _c: *mut c_void, sp: *mut u64, m: *mut c_void) -> *const c_void {
        let mem = memory(m);
        let verts = e2e::guest_span(mem, arg(sp, 0), arg(sp, 1).max(0) as usize * 16);
        let cmds = e2e::guest_span(mem, arg(sp, 2), arg(sp, 3).max(0) as usize * 4);
        if let (Some(v), Some(c)) = (verts, cmds) {
            e2e::host_render(v, c);
        }
        std::ptr::null()
    }

    pub(crate) struct Wasm3Guest {
        funcs: [IM3Function; 3],
        runtime: IM3Runtime,
        env: IM3Environment,
        // wasm3 reads the bytes for the module's lifetime.
        _bytes: Vec<u8>,
    }

    impl Wasm3Guest {
        fn call(&mut self, which: usize, args: &[i32]) -> Result<i32> {
            let argv: Vec<*const c_void> = args.iter().map(|a| a as *const i32 as *const c_void).collect();
            m3_ok(unsafe { m3_Call(self.funcs[which], args.len() as c_uint, argv.as_ptr()) })
                .map_err(|e| anyhow!("wasm3 m3_Call trap: {e}"))?;
            let mut ret: i32 = 0;
            let retptrs: [*mut c_void; 1] = [&mut ret as *mut i32 as *mut c_void];
            m3_ok(unsafe { m3_GetResults(self.funcs[which], 1, retptrs.as_ptr()) })
                .map_err(|e| anyhow!("wasm3 m3_GetResults failed: {e}"))?;
            Ok(ret)
        }
    }

    impl e2e::Guest for Wasm3Guest {
        fn init(&mut self, scene: i32, width: i32, height: i32) -> Result<i32> {
            self.call(0, &[scene, width, height])
        }
        fn frame(&mut self, index: i32, count: i32) -> Result<i32> {
            self.call(1, &[index, count])
        }
        fn mem_pages(&mut self) -> Result<i32> {
            self.call(2, &[])
        }
    }

    impl Drop for Wasm3Guest {
        fn drop(&mut self) {
            unsafe {
                m3_FreeRuntime(self.runtime);
                m3_FreeEnvironment(self.env);
            }
        }
    }

    pub(crate) fn guest(wasm: &[u8]) -> Result<Box<dyn e2e::Guest>> {
        init()?;
        let bytes = wasm.to_vec();
        let env = unsafe { m3_NewEnvironment() };
        if env.is_null() {
            return Err(anyhow!("m3_NewEnvironment returned NULL"));
        }
        // 1 MiB: usvg's parser recurses deeper than the micro-benchmarks.
        let runtime = unsafe { m3_NewRuntime(env, 1024 * 1024, std::ptr::null_mut()) };
        if runtime.is_null() {
            unsafe { m3_FreeEnvironment(env) };
            return Err(anyhow!("m3_NewRuntime returned NULL"));
        }
        let fail = |e: String| {
            unsafe {
                m3_FreeRuntime(runtime);
                m3_FreeEnvironment(env);
            }
            anyhow!(e)
        };
        let mut module: IM3Module = std::ptr::null_mut();
        if let Err(e) = m3_ok(unsafe { m3_ParseModule(env, &mut module, bytes.as_ptr(), bytes.len() as c_uint) }) {
            return Err(fail(format!("wasm3 m3_ParseModule failed: {e}")));
        }
        if let Err(e) = m3_ok(unsafe { m3_LoadModule(runtime, module) }) {
            unsafe { m3_FreeModule(module) };
            return Err(fail(format!("wasm3 m3_LoadModule failed: {e}")));
        }
        let links: [(&str, &str, M3RawCall); 5] = [
            ("set_size", "v(iii)", set_size),
            ("image_alloc", "i(iiii)", image_alloc),
            ("image_update", "i(iiiiiiii)", image_update),
            ("image_delete", "v(i)", image_delete),
            ("render", "v(iiii)", render),
        ];
        let fvg = std::ffi::CString::new("fvg")?;
        for (name, sig, f) in links {
            let n = std::ffi::CString::new(name)?;
            let sg = std::ffi::CString::new(sig)?;
            if let Err(e) = m3_ok(unsafe { m3_LinkRawFunction(module, fvg.as_ptr(), n.as_ptr(), sg.as_ptr(), f) }) {
                // An import the guest does not use is not an error.
                if !e.contains("function lookup failed") {
                    return Err(fail(format!("wasm3 m3_LinkRawFunction(fvg.{name}) failed: {e}")));
                }
            }
        }
        let mut funcs = [std::ptr::null_mut(); 3];
        for (f, name) in funcs.iter_mut().zip(["fvg_init", "fvg_frame", "fvg_mem_pages"]) {
            let c = std::ffi::CString::new(name)?;
            if let Err(e) = m3_ok(unsafe { m3_FindFunction(f, runtime, c.as_ptr()) }) {
                return Err(fail(format!("wasm3 m3_FindFunction({name}) failed: {e}")));
            }
        }
        Ok(Box::new(Wasm3Guest { funcs, runtime, env, _bytes: bytes }))
    }
}

#[cfg(feature = "femtovg-e2e")]
pub(crate) fn femtovg_guest(wasm: &'static [u8]) -> Result<Box<dyn crate::femtovg_e2e::Guest>> {
    femtovg_binding::guest(wasm)
}
