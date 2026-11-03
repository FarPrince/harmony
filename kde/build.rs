use cxx_qt_build::{CxxQtBuilder, QmlFile, QmlModule};

fn main() {
    // the shader is compiled with Qt's own qsb, next to the source ($QSB, else where Debian or Fedora put it)
    let qsb = std::env::var("QSB").unwrap_or_else(|_| {
        ["/usr/lib/qt6/bin/qsb", "/usr/lib64/qt6/bin/qsb", "/usr/bin/qsb-qt6"]
            .into_iter()
            .find(|p| std::path::Path::new(p).exists())
            .unwrap_or("qsb")
            .into()
    });
    for shader in ["rounded", "frosty", "edgefade"] {
        let (src, out) = (
            format!("shaders/{shader}.frag"),
            format!("shaders/{shader}.frag.qsb"),
        );
        let args = [
            "--glsl",
            "100 es,120,150",
            "--hlsl",
            "50",
            "--msl",
            "12",
            "-o",
            &out,
            &src,
        ];
        // in the format Qt 6.4 reads (newer qsb writes a newer one by default), so the committed .qsb files work with any
        // Qt 6.4 or later; a qsb too old to know the option writes an old format anyway
        let ok = |extra: &[&str]| {
            matches!(std::process::Command::new(&qsb).args(extra).args(args).status(), Ok(s) if s.success())
        };
        if !ok(&["--qsbversion", "64"]) && !ok(&[]) {
            println!("cargo::warning=qsb failed for {src}; using the shader compiled before");
        }
        println!("cargo::rerun-if-changed={src}");
    }
    println!("cargo::rerun-if-changed=assets");
    for dir in ["qml", "qml/components", "qml/pages", "qml/np", "qml/panels"] {
        println!("cargo::rerun-if-changed={dir}"); // a file added or removed
    }

    let mut qml: Vec<QmlFile> = vec![
        QmlFile::from("qml/Theme.qml").singleton(true),
        QmlFile::from("qml/Icons.qml").singleton(true),
        QmlFile::from("qml/Nav.qml").singleton(true),
    ];
    for dir in ["qml", "qml/components", "qml/pages", "qml/np", "qml/panels"] {
        let mut files: Vec<_> = std::fs::read_dir(dir)
            .unwrap()
            .flatten()
            .map(|e| e.path())
            .filter(|p| p.extension().is_some_and(|e| e == "qml"))
            .collect();
        files.sort();
        for f in files {
            let name = f.file_name().unwrap().to_string_lossy().into_owned();
            println!("cargo::rerun-if-changed={}", f.display());
            if dir == "qml" && ["Theme.qml", "Icons.qml", "Nav.qml"].contains(&name.as_str()) {
                continue;
            }
            qml.push(QmlFile::from(f));
        }
    }
    CxxQtBuilder::new_qml_module(QmlModule::new("Harmony").qml_files(qml))
        .files(["src/bridge.rs"])
        .qrc("assets/assets.qrc")
        .qt_module("Quick")
        .build();
}
