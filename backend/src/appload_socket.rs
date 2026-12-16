//! The AppLoad socket's send buffer. appload-client sends each reply as one
//! SOCK_SEQPACKET record after a separate header record, and Linux refuses a
//! record longer than the socket's send buffer less 32 bytes
//! (`unix_dgram_sendmsg`). The default buffer follows the size of the
//! kernel's packet structures (`SK_WMEM_MAX`): 208 KiB on a 64-bit kernel,
//! but less on a 32-bit one such as the reMarkable 2's, below the replies
//! this backend lets through. A refused body after its header has gone
//! would break the framing, so the buffer is widened at start and the reply
//! limit fitted to what the kernel then grants.

use std::io;
use std::os::unix::io::RawFd;

/// What Linux keeps back from the send buffer for a record (`af_unix.c`).
const RECORD_OVERHEAD: usize = 32;

fn get_int(fd: RawFd, level: libc::c_int, name: libc::c_int) -> io::Result<libc::c_int> {
    let mut value: libc::c_int = 0;
    let mut len = std::mem::size_of::<libc::c_int>() as libc::socklen_t;
    let status = unsafe { libc::getsockopt(fd, level, name, &mut value as *mut _ as *mut libc::c_void, &mut len) };
    if status == 0 { Ok(value) } else { Err(io::Error::last_os_error()) }
}

/// Asks for a send buffer to hold a `wanted`-byte record and returns the
/// longest record the buffer then granted holds. The kernel doubles the ask
/// up to `wmem_max` (`sock_setsockopt`), and the answer read back is what it
/// kept, whatever it was asked.
pub fn widen_send_buffer(fd: RawFd, wanted: usize) -> io::Result<usize> {
    let ask = libc::c_int::try_from(wanted + RECORD_OVERHEAD).unwrap_or(libc::c_int::MAX);
    // A refusal leaves the buffer as it was, which the read below reports.
    let _ = unsafe {
        libc::setsockopt(fd, libc::SOL_SOCKET, libc::SO_SNDBUF,
            &ask as *const _ as *const libc::c_void, std::mem::size_of::<libc::c_int>() as libc::socklen_t)
    };
    let granted = get_int(fd, libc::SOL_SOCKET, libc::SO_SNDBUF)?;
    Ok(usize::try_from(granted).unwrap_or(0).saturating_sub(RECORD_OVERHEAD))
}

/// The process's Unix SOCK_SEQPACKET sockets: AppLoad's own, as the backend
/// opens no other.
pub fn seqpacket_sockets() -> Vec<RawFd> {
    let Ok(entries) = std::fs::read_dir("/proc/self/fd") else { return Vec::new() };
    let mut fds: Vec<RawFd> = entries
        .filter_map(|entry| entry.ok()?.file_name().to_str()?.parse().ok())
        .filter(|&fd| {
            get_int(fd, libc::SOL_SOCKET, libc::SO_TYPE).is_ok_and(|kind| kind == libc::SOCK_SEQPACKET)
                && get_int(fd, libc::SOL_SOCKET, libc::SO_DOMAIN).is_ok_and(|domain| domain == libc::AF_UNIX)
        })
        .collect();
    fds.sort_unstable();
    fds
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pair() -> (RawFd, RawFd) {
        let mut fds = [0; 2];
        assert_eq!(unsafe { libc::socketpair(libc::AF_UNIX, libc::SOCK_SEQPACKET, 0, fds.as_mut_ptr()) }, 0);
        (fds[0], fds[1])
    }

    fn send(fd: RawFd, len: usize) -> io::Result<usize> {
        let body = vec![b'x'; len];
        let sent = unsafe { libc::send(fd, body.as_ptr() as *const libc::c_void, len, 0) };
        if sent < 0 { Err(io::Error::last_os_error()) } else { Ok(sent as usize) }
    }

    fn drain(fd: RawFd) {
        let mut buffer = vec![0u8; 1 << 20];
        unsafe { libc::recv(fd, buffer.as_mut_ptr() as *mut libc::c_void, buffer.len(), libc::MSG_DONTWAIT) };
    }

    // A 32-bit kernel's default buffer (160 KiB here) refuses a 192 KiB
    // reply outright. Widened, the same socket takes it whole, and the
    // limit read back is exact: one byte more is refused.
    #[test]
    fn a_small_default_buffer_is_widened_to_take_the_largest_reply() {
        let (ours, theirs) = pair();
        let small: libc::c_int = 80 * 1024;
        unsafe {
            libc::setsockopt(ours, libc::SOL_SOCKET, libc::SO_SNDBUF,
                &small as *const _ as *const libc::c_void, std::mem::size_of::<libc::c_int>() as libc::socklen_t);
        }
        let largest = 192 * 1024;
        assert_eq!(send(ours, largest).unwrap_err().raw_os_error(), Some(libc::EMSGSIZE));
        let fits = widen_send_buffer(ours, largest).unwrap();
        assert!(fits >= largest, "{fits}");
        assert_eq!(send(ours, largest).unwrap(), largest);
        drain(theirs);
        assert_eq!(send(ours, fits).unwrap(), fits);
        drain(theirs);
        assert_eq!(send(ours, fits + 1).unwrap_err().raw_os_error(), Some(libc::EMSGSIZE));
        assert!(seqpacket_sockets().contains(&ours));
        unsafe { libc::close(ours); libc::close(theirs); }
    }
}
