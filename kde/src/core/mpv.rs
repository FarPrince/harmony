// A thin, safe wrapper over the parts of libmpv's client API Harmony uses. Each player has an event thread; it turns
// mpv's events into [Event]s and hands them to a sink. Position reports are thinned out there: one a second, plus a
// seek, plus every crossing of a watch point (the start of a lyric line), so the UI hears about the position only when
// something it shows would change.
#![allow(non_camel_case_types)]
use std::ffi::{c_char, c_int, c_void, CStr, CString};
use std::sync::{Arc, Mutex};

#[repr(C)]
struct mpv_handle {
    _p: [u8; 0],
}

#[repr(C)]
struct mpv_event {
    event_id: c_int,
    error: c_int,
    reply_userdata: u64,
    data: *mut c_void,
}

#[repr(C)]
struct mpv_event_property {
    name: *const c_char,
    format: c_int,
    data: *mut c_void,
}

#[repr(C)]
struct mpv_event_end_file {
    reason: c_int,
    error: c_int,
}

const FORMAT_NONE: c_int = 0;
const FORMAT_STRING: c_int = 1;
const FORMAT_FLAG: c_int = 3;
const FORMAT_INT64: c_int = 4;
const FORMAT_DOUBLE: c_int = 5;

const EV_SHUTDOWN: c_int = 1;
const EV_END_FILE: c_int = 7;
const EV_FILE_LOADED: c_int = 8;
const EV_PLAYBACK_RESTART: c_int = 21;
const EV_PROPERTY_CHANGE: c_int = 22;

const END_EOF: c_int = 0;
const END_ERROR: c_int = 4;

#[link(name = "mpv")]
extern "C" {
    fn mpv_create() -> *mut mpv_handle;
    fn mpv_initialize(ctx: *mut mpv_handle) -> c_int;
    fn mpv_terminate_destroy(ctx: *mut mpv_handle);
    fn mpv_set_option_string(
        ctx: *mut mpv_handle,
        name: *const c_char,
        data: *const c_char,
    ) -> c_int;
    fn mpv_command(ctx: *mut mpv_handle, args: *mut *const c_char) -> c_int;
    fn mpv_set_property(
        ctx: *mut mpv_handle,
        name: *const c_char,
        format: c_int,
        data: *mut c_void,
    ) -> c_int;
    fn mpv_set_property_string(
        ctx: *mut mpv_handle,
        name: *const c_char,
        data: *const c_char,
    ) -> c_int;
    fn mpv_get_property_string(ctx: *mut mpv_handle, name: *const c_char) -> *mut c_char;
    #[link_name = "mpv_get_property"]
    fn mpv_get_property_double(
        ctx: *mut mpv_handle,
        name: *const c_char,
        format: c_int,
        data: *mut c_void,
    ) -> c_int;
    fn mpv_observe_property(
        ctx: *mut mpv_handle,
        id: u64,
        name: *const c_char,
        format: c_int,
    ) -> c_int;
    fn mpv_wait_event(ctx: *mut mpv_handle, timeout: f64) -> *mut mpv_event;
    fn mpv_free(data: *mut c_void);
    fn mpv_error_string(error: c_int) -> *const c_char;
}

#[derive(Debug, Clone)]
pub enum Event {
    /// Seconds into the track; [jumped] after a seek or a load.
    Position {
        secs: f64,
        jumped: bool,
    },
    Duration(f64),
    Paused(bool),
    /// The track played to its end.
    Ended,
    Error(String),
    SampleRate(i64),
    Channels(String),
}

struct Handle(*mut mpv_handle);
// libmpv's client API is thread-safe.
unsafe impl Send for Handle {}
unsafe impl Sync for Handle {}

pub type Sink = Arc<dyn Fn(Event) + Send + Sync>;

pub struct Mpv {
    h: Arc<Handle>,
    /// Where the file being loaded starts: sought to once it is loaded (loadfile's own options differ between mpv
    /// versions).
    start: Arc<Mutex<Option<f64>>>,
    /// Seconds at which a position report always goes through (the lyric lines), sorted.
    pub watch: Arc<Mutex<Vec<f64>>>,
}

fn cs(s: &str) -> CString {
    CString::new(s.replace('\0', "")).unwrap()
}

impl Mpv {
    pub fn new(sink: Sink) -> Option<Mpv> {
        unsafe {
            // libmpv needs the C numeric locale (it refuses to start otherwise)
            libc::setlocale(libc::LC_NUMERIC, c"C".as_ptr());
            let h = mpv_create();
            if h.is_null() {
                return None;
            }
            for (k, v) in [
                ("vid", "no"),
                ("video", "no"),
                ("audio-display", "no"),
                ("idle", "yes"),
                ("keep-open", "no"),
                ("volume-max", "300"),
                ("audio-client-name", "Harmony"),
                ("terminal", "no"),
                ("input-default-bindings", "no"),
            ] {
                mpv_set_option_string(h, cs(k).as_ptr(), cs(v).as_ptr());
            }
            if mpv_initialize(h) < 0 {
                mpv_terminate_destroy(h);
                return None;
            }
            mpv_observe_property(h, 1, c"time-pos".as_ptr(), FORMAT_DOUBLE);
            mpv_observe_property(h, 2, c"duration".as_ptr(), FORMAT_DOUBLE);
            mpv_observe_property(h, 3, c"pause".as_ptr(), FORMAT_FLAG);
            mpv_observe_property(h, 4, c"audio-params/samplerate".as_ptr(), FORMAT_INT64);
            mpv_observe_property(h, 5, c"audio-params/hr-channels".as_ptr(), FORMAT_STRING);
            let h = Arc::new(Handle(h));
            let watch: Arc<Mutex<Vec<f64>>> = Arc::default();
            let start: Arc<Mutex<Option<f64>>> = Arc::default();
            let (eh, ew, es) = (h.clone(), watch.clone(), start.clone());
            std::thread::Builder::new()
                .name("mpv-events".into())
                .spawn(move || event_loop(eh, ew, es, sink))
                .ok()?;
            Some(Mpv { h, start, watch })
        }
    }

    fn command(&self, args: &[&str]) -> Result<(), String> {
        let owned: Vec<CString> = args.iter().map(|a| cs(a)).collect();
        let mut ptrs: Vec<*const c_char> = owned.iter().map(|c| c.as_ptr()).collect();
        ptrs.push(std::ptr::null());
        let r = unsafe { mpv_command(self.h.0, ptrs.as_mut_ptr()) };
        if r < 0 {
            Err(err(r))
        } else {
            Ok(())
        }
    }

    pub fn set(&self, name: &str, value: &str) -> Result<(), String> {
        let r = unsafe { mpv_set_property_string(self.h.0, cs(name).as_ptr(), cs(value).as_ptr()) };
        if r < 0 {
            Err(format!("{name}: {}", err(r)))
        } else {
            Ok(())
        }
    }

    pub fn set_f64(&self, name: &str, mut v: f64) {
        unsafe {
            mpv_set_property(
                self.h.0,
                cs(name).as_ptr(),
                FORMAT_DOUBLE,
                &mut v as *mut f64 as *mut c_void,
            )
        };
    }

    pub fn set_flag(&self, name: &str, on: bool) {
        let mut v: c_int = on as c_int;
        unsafe {
            mpv_set_property(
                self.h.0,
                cs(name).as_ptr(),
                FORMAT_FLAG,
                &mut v as *mut c_int as *mut c_void,
            )
        };
    }

    pub fn get(&self, name: &str) -> String {
        unsafe {
            let p = mpv_get_property_string(self.h.0, cs(name).as_ptr());
            if p.is_null() {
                return String::new();
            }
            let s = CStr::from_ptr(p).to_string_lossy().into_owned();
            mpv_free(p as *mut c_void);
            s
        }
    }

    /// [start]: where in the track to begin.
    pub fn open(&self, path: &str, play: bool, start: f64) -> Result<(), String> {
        self.set_flag("pause", !play);
        *self.start.lock().unwrap() = (start > 0.0).then_some(start);
        self.command(&["loadfile", path, "replace"])
    }

    pub fn stop(&self) {
        let _ = self.command(&["stop"]);
    }

    pub fn seek(&self, secs: f64) {
        let _ = self.command(&["seek", &format!("{:.3}", secs.max(0.0)), "absolute+exact"]);
    }

    pub fn set_volume(&self, v: f64) {
        self.set_f64("volume", v);
    }
}

impl Drop for Mpv {
    fn drop(&mut self) {
        // the event thread ends on the shutdown event
        let _ = self.command(&["quit"]);
    }
}

fn err(code: c_int) -> String {
    unsafe {
        CStr::from_ptr(mpv_error_string(code))
            .to_string_lossy()
            .into_owned()
    }
}

fn event_loop(
    h: Arc<Handle>,
    watch: Arc<Mutex<Vec<f64>>>,
    start: Arc<Mutex<Option<f64>>>,
    sink: Sink,
) {
    let mut last = -1.0f64;
    let mut jump = true;
    // between loading a file and the seek to its start position: the 0 it reports first is not shown
    let mut to_start = false;
    loop {
        let ev = unsafe { &*mpv_wait_event(h.0, -1.0) };
        match ev.event_id {
            EV_SHUTDOWN => {
                unsafe { mpv_terminate_destroy(h.0) };
                return;
            }
            EV_FILE_LOADED => {
                jump = true;
                if let Some(t) = start.lock().unwrap().take() {
                    let args = [cs("seek"), cs(&format!("{t:.3}")), cs("absolute+exact")];
                    let mut ptrs: Vec<*const c_char> = args.iter().map(|c| c.as_ptr()).collect();
                    ptrs.push(std::ptr::null());
                    to_start = unsafe { mpv_command(h.0, ptrs.as_mut_ptr()) } >= 0;
                }
            }
            EV_PLAYBACK_RESTART => {
                // where playback stands after a load or a seek, asked for (its own report may have come before this)
                to_start = false;
                let mut secs = 0f64;
                let r = unsafe {
                    mpv_get_property_double(
                        h.0,
                        c"time-pos".as_ptr(),
                        FORMAT_DOUBLE,
                        &mut secs as *mut f64 as *mut c_void,
                    )
                };
                if r >= 0 {
                    sink(Event::Position { secs, jumped: true });
                    last = secs;
                    jump = false;
                } else {
                    jump = true;
                }
            }
            EV_END_FILE => {
                let e = unsafe { &*(ev.data as *const mpv_event_end_file) };
                if e.reason == END_EOF {
                    sink(Event::Ended);
                } else if e.reason == END_ERROR {
                    sink(Event::Error(err(e.error)));
                }
            }
            EV_PROPERTY_CHANGE => {
                let p = unsafe { &*(ev.data as *const mpv_event_property) };
                if p.format == FORMAT_NONE || p.data.is_null() {
                    continue;
                }
                match ev.reply_userdata {
                    // nothing before the seek to a saved start position: that would show 0 first
                    1 if p.format == FORMAT_DOUBLE
                        && !to_start
                        && start.lock().unwrap().is_none() =>
                    {
                        let secs = unsafe { *(p.data as *const f64) };
                        let crossed = {
                            let w = watch.lock().unwrap();
                            let (a, b) = if last <= secs {
                                (last, secs)
                            } else {
                                (secs, last)
                            };
                            // a line starts 0.15 s early (Lyrics::active_at)
                            w.iter().any(|&t| t - 0.15 > a && t - 0.15 <= b)
                        };
                        if jump
                            || crossed
                            || secs.floor() != last.floor()
                            || (secs - last).abs() > 1.5
                        {
                            sink(Event::Position {
                                secs,
                                jumped: jump || (secs - last).abs() > 1.5,
                            });
                            last = secs;
                            jump = false;
                        }
                    }
                    2 if p.format == FORMAT_DOUBLE => {
                        sink(Event::Duration(unsafe { *(p.data as *const f64) }))
                    }
                    3 if p.format == FORMAT_FLAG => {
                        sink(Event::Paused(unsafe { *(p.data as *const c_int) } != 0))
                    }
                    4 if p.format == FORMAT_INT64 => {
                        sink(Event::SampleRate(unsafe { *(p.data as *const i64) }))
                    }
                    5 if p.format == FORMAT_STRING => {
                        let s = unsafe { CStr::from_ptr(*(p.data as *const *const c_char)) };
                        sink(Event::Channels(s.to_string_lossy().into_owned()));
                    }
                    _ => {}
                }
            }
            _ => {}
        }
    }
}
