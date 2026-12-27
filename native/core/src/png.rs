//! A PNG picture as a `data:` address, for a small picture that a page shows, such as the icon of a window. Written by hand, so the build downloads nothing.
//! The pixels are not compressed: an icon of 32 pixels is about 4 KB, and a page keeps it.

const BASE64: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

pub fn base64(bytes: &[u8]) -> String {
    let mut text = String::with_capacity(bytes.len().div_ceil(3) * 4);
    for group in bytes.chunks(3) {
        let value = u32::from(group[0]) << 16 | u32::from(*group.get(1).unwrap_or(&0)) << 8 | u32::from(*group.get(2).unwrap_or(&0));
        for place in 0..4 {
            if place <= group.len() {
                text.push(BASE64[(value >> (18 - 6 * place) & 63) as usize] as char);
            } else {
                text.push('=');
            }
        }
    }
    text
}

/// The bytes of a Base64 text. None for a text that is not Base64. Line ends and spaces do not count.
pub fn from_base64(text: &str) -> Option<Vec<u8>> {
    let digits: Vec<u8> = text.bytes().filter(|byte| !byte.is_ascii_whitespace()).collect();
    if !digits.len().is_multiple_of(4) {
        return None;
    }
    let end_signs = digits.iter().rev().take(2).take_while(|byte| **byte == b'=').count();
    let mut bytes = Vec::with_capacity(digits.len() * 3 / 4);
    for group in digits[..digits.len() - end_signs].chunks(4) {
        let mut value = 0u32;
        for digit in group {
            value = value << 6 | BASE64.iter().position(|known| known == digit)? as u32;
        }
        value <<= 6 * (4 - group.len());
        bytes.extend(&value.to_be_bytes()[1..group.len()]);
    }
    Some(bytes)
}

/// The check number of a PNG part.
fn crc32(bytes: &[u8]) -> u32 {
    let mut crc = u32::MAX;
    for byte in bytes {
        crc ^= u32::from(*byte);
        for _ in 0..8 {
            crc = if crc & 1 != 0 { crc >> 1 ^ 0xEDB8_8320 } else { crc >> 1 };
        }
    }
    !crc
}

/// The check number of the pixel data.
fn adler32(bytes: &[u8]) -> u32 {
    let (mut low, mut high) = (1u32, 0u32);
    for byte in bytes {
        low = (low + u32::from(*byte)) % 65521;
        high = (high + low) % 65521;
    }
    high << 16 | low
}

fn part(file: &mut Vec<u8>, name: &[u8; 4], data: &[u8]) {
    file.extend((data.len() as u32).to_be_bytes());
    let start = file.len();
    file.extend(name);
    file.extend(data);
    let check = crc32(&file[start..]);
    file.extend(check.to_be_bytes());
}

/// A PNG file from pixels of red, green, blue and alpha, the top line first. None when the count of bytes is not `width * height * 4`.
pub fn png(width: u32, height: u32, rgba: &[u8]) -> Option<Vec<u8>> {
    if width == 0 || height == 0 || rgba.len() != width as usize * height as usize * 4 {
        return None;
    }
    // Each line begins with the filter 0: the bytes are as they are.
    let mut lines = Vec::with_capacity(rgba.len() + height as usize);
    for line in rgba.chunks(width as usize * 4) {
        lines.push(0);
        lines.extend(line);
    }
    // The zlib form without compression: blocks of at most 65535 bytes, each with its length and the inverse of its length.
    let mut data = vec![0x78, 0x01];
    let blocks: Vec<&[u8]> = lines.chunks(65535).collect();
    for (place, block) in blocks.iter().enumerate() {
        data.push(u8::from(place + 1 == blocks.len()));
        data.extend((block.len() as u16).to_le_bytes());
        data.extend((!(block.len() as u16)).to_le_bytes());
        data.extend(*block);
    }
    data.extend(adler32(&lines).to_be_bytes());
    let mut file = vec![0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A];
    let mut header = Vec::new();
    header.extend(width.to_be_bytes());
    header.extend(height.to_be_bytes());
    // 8 bits for each color, colors with alpha, the standard compression, filter and line order.
    header.extend([8, 6, 0, 0, 0]);
    part(&mut file, b"IHDR", &header);
    part(&mut file, b"IDAT", &data);
    part(&mut file, b"IEND", &[]);
    Some(file)
}

/// The picture as an address that a page can show.
pub fn png_address(width: u32, height: u32, rgba: &[u8]) -> Option<String> {
    png(width, height, rgba).map(|file| format!("data:image/png;base64,{}", base64(&file)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base64_and_the_check_numbers_are_the_known_ones() {
        for bytes in [&b""[..], b"f", b"fo", b"foo", &[0, 255, 128, 7]] {
            assert_eq!(from_base64(&base64(bytes)).as_deref(), Some(bytes));
        }
        assert_eq!((from_base64("Zg="), from_base64("Z%=="), from_base64("Zm9v\r\nYmFy")), (None, None, Some(b"foobar".to_vec())));
        assert_eq!((base64(b""), base64(b"f"), base64(b"fo"), base64(b"foo"), base64(b"foobar")), (String::new(), "Zg==".to_string(), "Zm8=".to_string(), "Zm9v".to_string(), "Zm9vYmFy".to_string()));
        assert_eq!(crc32(b"123456789"), 0xCBF4_3926);
        assert_eq!(adler32(b"Wikipedia"), 0x11E6_0398);
    }

    #[test]
    fn a_picture_of_one_red_pixel_is_the_known_file() {
        let file = png(1, 1, &[255, 0, 0, 255]).unwrap();
        assert_eq!(&file[..8], &[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]);
        // IHDR: length 13, then the name, the sizes and the kind, then its check number.
        assert_eq!(&file[8..33], &[0, 0, 0, 13, b'I', b'H', b'D', b'R', 0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 0x1F, 0x15, 0xC4, 0x89]);
        // IDAT: the zlib start, one last block of 5 bytes (filter and pixel), the check number of the data.
        assert_eq!(&file[33..41], &[0, 0, 0, 16, b'I', b'D', b'A', b'T']);
        assert_eq!(&file[41..52], &[0x78, 0x01, 1, 5, 0, 0xFA, 0xFF, 0, 255, 0, 0]);
        assert_eq!(&file[file.len() - 12..], &[0, 0, 0, 0, b'I', b'E', b'N', b'D', 0xAE, 0x42, 0x60, 0x82]);
        assert!(png(2, 2, &[0; 15]).is_none() && png(0, 1, &[]).is_none());
        assert!(png_address(1, 1, &[255, 0, 0, 255]).unwrap().starts_with("data:image/png;base64,iVBORw0KGgo"));
    }

    #[test]
    fn a_big_picture_has_more_than_one_block() {
        let (width, height) = (200u32, 100u32);
        let file = png(width, height, &vec![7; (width * height * 4) as usize]).unwrap();
        // 80100 bytes of lines: one block of 65535 and one of 14565, 5 bytes of start for each, 2 of the zlib start, 4 of the check number.
        assert_eq!(file.len(), 8 + 25 + 12 + (80_100 + 10 + 6) + 12);
    }
}
