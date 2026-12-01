//! Fondo de escritorio con el número del puesto (Faro 0.9). La interfaz de la sesión dibuja la imagen
//! (ui/fondo.js) y aquí se guarda y se pone como fondo de la cuenta. El fondo es de cada cuenta, así que
//! lo pone la interfaz, que corre como la persona, y no el servicio del sistema.

use crate::registro;
use base64::Engine;
use sha2::{Digest, Sha256};
use std::path::{Path, PathBuf};

/// Una imagen de fondo no debería pasar de unos pocos MB; esto solo evita llenar el disco por error.
const MAXIMO_BYTES: usize = 25 * 1024 * 1024;

/// Cuenta del sistema de esta sesión, en minúsculas (para compararla con `faro_fondo_cuentas`).
#[tauri::command]
pub fn fondo_cuenta() -> Option<String> {
    crate::inventario::cuenta().map(|c| c.to_lowercase())
}

/// Guarda la imagen (PNG en base64) y la pone de fondo. Devuelve dónde quedó.
#[tauri::command]
pub async fn fondo_aplicar(png: String) -> Result<String, String> {
    tauri::async_runtime::spawn_blocking(move || {
        let r = guardar_y_poner(&png);
        match &r {
            Ok(ruta) => registro::info(format!("Fondo de escritorio puesto: {ruta}")),
            Err(e) => registro::aviso(format!("No se pudo poner el fondo de escritorio: {e}")),
        }
        r
    })
    .await
    .map_err(|e| e.to_string())?
}

fn guardar_y_poner(png: &str) -> Result<String, String> {
    let datos = png.rsplit(',').next().unwrap_or(png);
    let bytes = base64::engine::general_purpose::STANDARD.decode(datos.trim()).map_err(|_| "La imagen no es válida.".to_string())?;
    if bytes.len() > MAXIMO_BYTES || !bytes.starts_with(b"\x89PNG") {
        return Err("La imagen no es válida.".into());
    }
    let carpeta = carpeta().ok_or("No se encontró la carpeta de datos de la cuenta.")?;
    std::fs::create_dir_all(&carpeta).map_err(|e| e.to_string())?;
    // Un nombre por contenido: GNOME no vuelve a leer un archivo que cambió con el mismo nombre.
    let nombre = format!("fondo-{}.png", &hex::encode(Sha256::digest(&bytes))[..12]);
    let ruta = carpeta.join(&nombre);
    if !ruta.exists() {
        std::fs::write(&ruta, &bytes).map_err(|e| e.to_string())?;
    }
    borrar_anteriores(&carpeta, &nombre);
    poner(&ruta)?;
    Ok(ruta.display().to_string())
}

fn carpeta() -> Option<PathBuf> {
    Some(dirs::data_local_dir()?.join(if cfg!(windows) { "LADME Faro" } else { "ladme-faro" }))
}

fn borrar_anteriores(carpeta: &Path, actual: &str) {
    let Ok(lista) = std::fs::read_dir(carpeta) else { return };
    for e in lista.flatten() {
        let n = e.file_name().to_string_lossy().to_string();
        if n.starts_with("fondo-") && n.ends_with(".png") && n != actual {
            let _ = std::fs::remove_file(e.path());
        }
    }
}

/// Windows: si una directiva de grupo fija el fondo, Windows ignora el que ponga Faro.
#[cfg(windows)]
pub fn fondo_fijado_por_directiva() -> bool {
    use winreg::enums::{HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE};
    let ruta = r"Software\Microsoft\Windows\CurrentVersion\Policies\System";
    [HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE].into_iter().any(|raiz| {
        winreg::RegKey::predef(raiz)
            .open_subkey(ruta)
            .and_then(|k| k.get_value::<String, _>("Wallpaper"))
            .is_ok_and(|v| !v.trim().is_empty())
    })
}

#[cfg(windows)]
fn poner(ruta: &Path) -> Result<(), String> {
    use std::os::windows::ffi::OsStrExt;
    use windows_sys::Win32::UI::WindowsAndMessaging::{SystemParametersInfoW, SPIF_SENDCHANGE, SPIF_UPDATEINIFILE, SPI_SETDESKWALLPAPER};
    use winreg::enums::{HKEY_CURRENT_USER, KEY_SET_VALUE};
    if fondo_fijado_por_directiva() {
        return Err("una directiva de grupo fija el fondo de este equipo".into());
    }
    // «Rellenar»: la imagen cubre la pantalla sin deformarse.
    if let Ok(k) = winreg::RegKey::predef(HKEY_CURRENT_USER).open_subkey_with_flags(r"Control Panel\Desktop", KEY_SET_VALUE) {
        let _ = k.set_value("WallpaperStyle", &"10");
        let _ = k.set_value("TileWallpaper", &"0");
    }
    let mut ancha: Vec<u16> = ruta.as_os_str().encode_wide().collect();
    ancha.push(0);
    // SAFETY: la ruta termina en cero y vive hasta que vuelve la llamada.
    let ok = unsafe { SystemParametersInfoW(SPI_SETDESKWALLPAPER, 0, ancha.as_mut_ptr().cast(), SPIF_UPDATEINIFILE | SPIF_SENDCHANGE) };
    if ok == 0 {
        return Err(std::io::Error::last_os_error().to_string());
    }
    Ok(())
}

#[cfg(target_os = "linux")]
fn poner(ruta: &Path) -> Result<(), String> {
    use std::process::Command;
    let escritorio = std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default().to_lowercase();
    if escritorio.contains("kde") {
        let ok = Command::new("plasma-apply-wallpaperimage").arg(ruta).status().map_err(|e| e.to_string())?.success();
        return if ok { Ok(()) } else { Err("plasma-apply-wallpaperimage falló".into()) };
    }
    // GNOME y los escritorios que usan sus ajustes (Ubuntu, Budgie, Pantheon…).
    let uri = format!("file://{}", ruta.display());
    let poner = |clave: &str, valor: &str| {
        Command::new("gsettings").args(["set", "org.gnome.desktop.background", clave, valor]).status().map(|s| s.success()).unwrap_or(false)
    };
    if !poner("picture-uri", &uri) {
        return Err(format!("este escritorio no permite cambiar el fondo con gsettings ({escritorio})"));
    }
    // Con el tema oscuro, GNOME 42 o superior usa picture-uri-dark (en versiones anteriores no existe).
    poner("picture-uri-dark", &uri);
    poner("picture-options", "zoom");
    Ok(())
}

#[cfg(not(any(windows, target_os = "linux")))]
fn poner(_ruta: &Path) -> Result<(), String> {
    Err("sistema no compatible".into())
}
