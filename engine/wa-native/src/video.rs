//! Safe owner for the OHOS codec handles. FFI buffers are copied before return.
use std::collections::HashSet;
use std::sync::{Mutex,atomic::{AtomicBool,Ordering}};

#[derive(Default)]
pub struct VideoHost {closed:AtomicBool,handles:Mutex<HashSet<u64>>}
impl VideoHost {
    pub fn open(&self,surface:u64,width:i32,height:i32,fps:i32)->Result<(u64,u64),String> {
        if self.closed.load(Ordering::Acquire){return Err("ENVIRONMENT_CLOSED".into());}
        let value=platform::open(surface,width,height,fps)?;
        let mut handles=self.handles.lock().map_err(|_|"CALL_VIDEO_SETUP_FAILED")?;
        if self.closed.load(Ordering::Acquire) {platform::close(value.0);return Err("ENVIRONMENT_CLOSED".into());}
        handles.insert(value.0);Ok(value)
    }
    pub fn close(&self,id:u64){if self.handles.lock().unwrap_or_else(|e|e.into_inner()).remove(&id){platform::close(id);}}
    pub fn clear(&self){let ids=self.handles.lock().unwrap_or_else(|e|e.into_inner()).drain().collect::<Vec<_>>();for id in ids{platform::close(id);}}
    pub fn close_all(&self){self.closed.store(true,Ordering::Release);self.clear();}
    fn check(&self,id:u64)->Result<(),String>{if self.closed.load(Ordering::Acquire)||!self.handles.lock().map_err(|_|"CALL_VIDEO_SESSION_CHANGED")?.contains(&id){return Err("CALL_VIDEO_SESSION_CHANGED".into());}Ok(())}
    pub fn read(&self,id:u64)->Result<Vec<u8>,String>{self.check(id)?;platform::read(id)}
    pub fn write(&self,id:u64,data:&[u8])->Result<(),String>{self.check(id)?;platform::write(id,data)}
    pub fn keyframe(&self,id:u64)->Result<(),String>{self.check(id)?;platform::keyframe(id)}
}
impl Drop for VideoHost{fn drop(&mut self){self.close_all();}}

#[cfg(target_env="ohos")]
mod platform {
    #[repr(C)]struct Open {handle:u64,surface:u64,stage:i32,code:i32}
    #[repr(C)]struct Bytes {data:*mut u8,size:usize}
    unsafe extern "C" {
        fn wh_video_open(surface:u64,width:i32,height:i32,fps:i32)->Open;
        fn wh_video_close(id:u64);
        fn wh_video_read(id:u64)->Bytes;
        fn wh_video_write(id:u64,data:*const u8,size:usize)->i32;
        fn wh_video_keyframe(id:u64)->i32;
        fn wh_video_error(id:u64)->i32;
        fn wh_video_free(data:*mut u8);
    }
    pub fn open(surface:u64,w:i32,h:i32,fps:i32)->Result<(u64,u64),String>{let v=unsafe{wh_video_open(surface,w,h,fps)};if v.handle==0{Err(format!("CALL_VIDEO_SETUP_FAILED:{}:{}",v.stage,v.code))}else{Ok((v.handle,v.surface))}}
    pub fn close(id:u64){unsafe{wh_video_close(id)}}
    pub fn read(id:u64)->Result<Vec<u8>,String>{
        if unsafe{wh_video_error(id)}!=0{return Err("CALL_VIDEO_CODEC_FAILED".into());}
        let bytes=unsafe{wh_video_read(id)};
        if bytes.data.is_null(){return Ok(Vec::new());}
        let result=if bytes.size>2*1024*1024{Err("INVALID_CALL_VIDEO".into())}else{Ok(unsafe{std::slice::from_raw_parts(bytes.data,bytes.size)}.to_vec())};
        unsafe{wh_video_free(bytes.data)};result
    }
    pub fn write(id:u64,data:&[u8])->Result<(),String>{if unsafe{wh_video_write(id,data.as_ptr(),data.len())}==0{Ok(())}else{Err("CALL_VIDEO_CODEC_FAILED".into())}}
    pub fn keyframe(id:u64)->Result<(),String>{if unsafe{wh_video_keyframe(id)}==0{Ok(())}else{Err("CALL_VIDEO_CODEC_FAILED".into())}}
}
#[cfg(not(target_env="ohos"))]
mod platform {
    pub fn open(_:u64,_:i32,_:i32,_:i32)->Result<(u64,u64),String>{Err("CALL_VIDEO_UNSUPPORTED".into())}
    pub fn close(_:u64){}
    pub fn read(_:u64)->Result<Vec<u8>,String>{Err("CALL_VIDEO_UNSUPPORTED".into())}
    pub fn write(_:u64,_:&[u8])->Result<(),String>{Err("CALL_VIDEO_UNSUPPORTED".into())}
    pub fn keyframe(_:u64)->Result<(),String>{Err("CALL_VIDEO_UNSUPPORTED".into())}
}
