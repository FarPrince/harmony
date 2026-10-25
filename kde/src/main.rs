mod app;
mod bridge;
mod core;

use cxx_qt_lib::{QGuiApplication, QQmlApplicationEngine, QString, QUrl};

fn main() {
    // Plasma's own file dialogs and colors come from its platform theme; a bare Qt session gets the portal
    if std::env::var_os("QT_QPA_PLATFORMTHEME").is_none()
        && std::env::var_os("KDE_FULL_SESSION").is_none()
    {
        std::env::set_var("QT_QPA_PLATFORMTHEME", "xdgdesktopportal");
    }
    let mut app = QGuiApplication::new();
    if let Some(mut a) = app.as_mut() {
        a.as_mut().set_application_name(&QString::from("Harmony"));
        a.as_mut().set_organization_name(&QString::from("Harmony"));
    }
    // the Wayland app id: Plasma finds the window's name and icon in the desktop file of this name
    QGuiApplication::set_desktop_file_name(&QString::from("harmony.rust"));
    let mut engine = QQmlApplicationEngine::new();
    if let Some(mut engine) = engine.as_mut() {
        // Qt before 6.5 does not look for QML modules in the resources by itself
        engine
            .as_mut()
            .add_import_path(&QString::from("qrc:/qt/qml"));
        // HARMONY_QML: another root file (for checking components one by one)
        let url = std::env::var("HARMONY_QML")
            .unwrap_or_else(|_| "qrc:/qt/qml/Harmony/qml/Main.qml".into());
        engine.load(&QUrl::from(url.as_str()));
    }
    if let Some(app) = app.as_mut() {
        app.exec();
    }
}
