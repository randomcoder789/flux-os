// Flux Camera - a small, touch-friendly camera app for Flux OS.
// Features: live preview, filters (Cozy, Noir, Cool, Bloom, Document scan),
// multi-shot burst, time-lapse, privacy shutter look, and one-tap hand-off of
// the current photo or a document scan to Flux AI. Low RAM: one preview
// image, no filters on a GPU, no extra libraries. With no camera it shows a
// clear message and can still open an image file for filters and AI.
#include "flux_theme.h"

#include <QApplication>
#include <QCamera>
#include <QDateTime>
#include <QDir>
#include <QFileDialog>
#include <QFileInfo>
#include <QHBoxLayout>
#include <QImage>
#include <QImageWriter>
#include <QLabel>
#include <QMediaCaptureSession>
#include <QMediaDevices>
#include <QPainter>
#include <QProcess>
#include <QPixmap>
#include <QPushButton>
#include <QStandardPaths>
#include <QStringList>
#include <QTimer>
#include <QTextStream>
#include <QVBoxLayout>
#include <QVideoFrame>
#include <QVideoSink>
#include <QWidget>
#include <QtGlobal>

namespace {

enum class Filter { None = 0, Cozy, Noir, Cool, Bloom, Scan };

QString filterName(Filter f)
{
    switch (f) {
    case Filter::None: return QStringLiteral("Natural");
    case Filter::Cozy: return QStringLiteral("Cozy warm");
    case Filter::Noir: return QStringLiteral("Noir");
    case Filter::Cool: return QStringLiteral("Cool dusk");
    case Filter::Bloom: return QStringLiteral("Soft bloom");
    case Filter::Scan: return QStringLiteral("Document scan");
    }
    return QStringLiteral("Natural");
}

int clamp255(int v) { return v < 0 ? 0 : (v > 255 ? 255 : v); }

QImage applyFilter(const QImage &src, Filter f)
{
    if (src.isNull()) return src;
    QImage img = src.convertToFormat(QImage::Format_ARGB32);
    if (f == Filter::None) return img;
    for (int y = 0; y < img.height(); ++y) {
        QRgb *line = reinterpret_cast<QRgb *>(img.scanLine(y));
        for (int x = 0; x < img.width(); ++x) {
            QRgb p = line[x];
            int r = qRed(p), g = qGreen(p), b = qBlue(p);
            switch (f) {
            case Filter::Cozy:
                r = clamp255(r + 26); g = clamp255(g + 10); b = clamp255(b - 22);
                break;
            case Filter::Noir: {
                const int gray = (r * 30 + g * 59 + b * 11) / 100;
                const int tone = clamp255((gray - 128) * 135 / 100 + 128);
                r = g = b = tone;
                break;
            }
            case Filter::Cool:
                r = clamp255(r - 18); g = clamp255(g + 4); b = clamp255(b + 28);
                break;
            case Filter::Bloom: {
                const int lum = (r + g + b) / 3;
                const int lift = lum > 150 ? 28 : 10;
                r = clamp255(r + lift); g = clamp255(g + lift); b = clamp255(b + lift);
                break;
            }
            case Filter::Scan: {
                const int gray = (r * 30 + g * 59 + b * 11) / 100;
                const int out = gray > 132 ? 250 : 28;
                r = g = b = out;
                break;
            }
            case Filter::None:
                break;
            }
            line[x] = qRgba(r, g, b, qAlpha(p));
        }
    }
    return img;
}

QString picturesDir()
{
    QString dir = QStandardPaths::writableLocation(QStandardPaths::PicturesLocation);
    if (dir.isEmpty()) dir = QDir::homePath() + QStringLiteral("/Pictures");
    dir += QStringLiteral("/Flux Camera");
    QDir().mkpath(dir);
    return dir;
}

} // namespace

class CameraWindow : public QWidget
{
public:
    explicit CameraWindow(QWidget *parent = nullptr) : QWidget(parent)
    {
        setWindowTitle(QStringLiteral("Flux Camera"));
        resize(900, 660);
        auto *outer = new QVBoxLayout(this);
        outer->setContentsMargins(14, 14, 14, 14);
        outer->setSpacing(10);

        auto *title = new QLabel(QStringLiteral("Flux Camera"));
        title->setStyleSheet(QStringLiteral("font-size:20px; font-weight:600; background:transparent;"));
        outer->addWidget(title);

        preview = new QLabel();
        preview->setAlignment(Qt::AlignCenter);
        preview->setMinimumHeight(340);
        preview->setText(QStringLiteral("Starting camera..."));
        preview->setStyleSheet(QStringLiteral("background:#0c0f14; border:1px solid #353b47; border-radius:12px;"));
        outer->addWidget(preview, 1);

        status = new QLabel(QStringLiteral("Ready"));
        status->setWordWrap(true);
        outer->addWidget(status);

        auto *row1 = new QHBoxLayout;
        auto addBtn = [&](QHBoxLayout *row, const QString &text, const QString &tip) {
            auto *b = new QPushButton(text);
            b->setToolTip(tip);
            b->setMinimumHeight(46);
            row->addWidget(b);
            return b;
        };
        shootBtn = addBtn(row1, QStringLiteral("Photo"), QStringLiteral("Save one filtered photo"));
        burstBtn = addBtn(row1, QStringLiteral("Burst x3"), QStringLiteral("Save three photos"));
        lapseBtn = addBtn(row1, QStringLiteral("Time-lapse"), QStringLiteral("Save a photo every 2 seconds"));
        filterBtn = addBtn(row1, QStringLiteral("Filter: Natural"), QStringLiteral("Cycle colour filters and document scan"));
        shutterBtn = addBtn(row1, QStringLiteral("Privacy shutter"), QStringLiteral("Stop the camera and cover the lens"));
        outer->addLayout(row1);

        auto *row2 = new QHBoxLayout;
        aiBtn = addBtn(row2, QStringLiteral("Ask Flux AI"), QStringLiteral("Send the current photo to Flux AI"));
        scanAiBtn = addBtn(row2, QStringLiteral("Scan to AI"), QStringLiteral("Document scan, then extract the text with Flux AI"));
        importBtn = addBtn(row2, QStringLiteral("Open image"), QStringLiteral("Pick an image file instead of a camera"));
        outer->addLayout(row2);

        connect(shootBtn, &QPushButton::clicked, this, [this] { capture(QStringLiteral("photo")); });
        connect(burstBtn, &QPushButton::clicked, this, [this] { burst(); });
        connect(lapseBtn, &QPushButton::clicked, this, [this] { toggleTimeLapse(); });
        connect(filterBtn, &QPushButton::clicked, this, [this] { cycleFilter(); });
        connect(shutterBtn, &QPushButton::clicked, this, [this] { toggleShutter(); });
        connect(aiBtn, &QPushButton::clicked, this, [this] { askAi(false); });
        connect(scanAiBtn, &QPushButton::clicked, this, [this] { askAi(true); });
        connect(importBtn, &QPushButton::clicked, this, [this] { openImage(); });

        lapseTimer = new QTimer(this);
        connect(lapseTimer, &QTimer::timeout, this, [this] { capture(QStringLiteral("lapse")); });

        session.setVideoSink(&frameSink);
        connect(&frameSink, &QVideoSink::videoFrameChanged, this, [this](const QVideoFrame &frame) {
            if (!frame.isValid()) return;
            const QImage img = frame.toImage();
            if (img.isNull()) return;
            current = img;
            updatePreview();
        });
        startCamera();
    }

private:
    QLabel *preview = nullptr;
    QLabel *status = nullptr;
    QPushButton *shootBtn = nullptr;
    QPushButton *burstBtn = nullptr;
    QPushButton *lapseBtn = nullptr;
    QPushButton *filterBtn = nullptr;
    QPushButton *shutterBtn = nullptr;
    QPushButton *aiBtn = nullptr;
    QPushButton *scanAiBtn = nullptr;
    QPushButton *importBtn = nullptr;
    QCamera camera;
    QMediaCaptureSession session;
    QVideoSink frameSink;
    QTimer *lapseTimer = nullptr;
    QImage current;
    Filter filter = Filter::None;
    bool shutterClosed = false;
    bool cameraOk = false;

    void startCamera()
    {
        const QCameraDevice dev = QMediaDevices::defaultVideoInput();
        if (dev.isNull()) {
            cameraOk = false;
            shutterClosed = false;
            preview->setText(QStringLiteral("No camera found.\nFlux Camera works with a camera when one appears.\nUse \"Open image\" to try filters and Flux AI on a picture."));
            status->setText(QStringLiteral("No camera: open an image to use the filters or AI scan."));
            setCaptureButtons(false);
            return;
        }
        camera.setCameraDevice(dev);
        session.setCamera(&camera);
        cameraOk = true;
        camera.start();
        status->setText(QStringLiteral("Camera: %1").arg(dev.description()));
        setCaptureButtons(true);
    }

    void setCaptureButtons(bool on)
    {
        shootBtn->setEnabled(on);
        burstBtn->setEnabled(on);
        lapseBtn->setEnabled(on);
        shutterBtn->setEnabled(cameraOk);
    }

    void updatePreview()
    {
        if (current.isNull()) return;
        const QImage out = applyFilter(current, filter);
        QSize target = preview->size();
        if (target.width() < 50 || target.height() < 50) target = QSize(640, 360);
        preview->setPixmap(QPixmap::fromImage(out).scaled(target, Qt::KeepAspectRatio, Qt::SmoothTransformation));
    }

    void cycleFilter()
    {
        filter = static_cast<Filter>((static_cast<int>(filter) + 1) % 6);
        filterBtn->setText(QStringLiteral("Filter: ") + filterName(filter));
        if (!current.isNull()) updatePreview();
        else preview->setText(QStringLiteral("Filter set: %1").arg(filterName(filter)));
        status->setText(QStringLiteral("Filter: %1").arg(filterName(filter)));
    }

    void toggleShutter()
    {
        if (!cameraOk) return;
        shutterClosed = !shutterClosed;
        if (shutterClosed) {
            camera.stop();
            preview->setPixmap(QPixmap());
            preview->setText(QStringLiteral("Privacy shutter closed.\nThe camera is stopped."));
            shutterBtn->setText(QStringLiteral("Open shutter"));
            setCaptureButtons(false);
            shutterBtn->setEnabled(true);
            status->setText(QStringLiteral("Privacy shutter closed."));
        } else {
            preview->setText(QStringLiteral("Starting camera..."));
            camera.start();
            shutterBtn->setText(QStringLiteral("Privacy shutter"));
            setCaptureButtons(true);
            status->setText(QStringLiteral("Privacy shutter open."));
        }
    }

    QString saveImage(const QImage &img, const QString &prefix)
    {
        const QString stamp = QDateTime::currentDateTime().toString(QStringLiteral("yyyy-MM-dd-HH-mm-ss-zzz"));
        const QString path = picturesDir() + QStringLiteral("/%1-%2.png").arg(prefix, stamp);
        QImageWriter writer(path, "png");
        if (!writer.write(img)) {
            status->setText(QStringLiteral("Could not save photo: %1").arg(writer.errorString()));
            return QString();
        }
        return path;
    }

    bool capture(const QString &prefix)
    {
        if (current.isNull()) {
            status->setText(QStringLiteral("No image yet."));
            return false;
        }
        const QImage out = applyFilter(current, filter);
        const QString path = saveImage(out, prefix);
        if (!path.isEmpty()) status->setText(QStringLiteral("Saved: %1").arg(path));
        return !path.isEmpty();
    }

    void burst()
    {
        for (int i = 0; i < 3; ++i) {
            QTimer::singleShot(i * 350, this, [this] { capture(QStringLiteral("burst")); });
        }
    }

    void toggleTimeLapse()
    {
        if (lapseTimer->isActive()) {
            lapseTimer->stop();
            lapseBtn->setText(QStringLiteral("Time-lapse"));
            status->setText(QStringLiteral("Time-lapse stopped."));
        } else {
            if (current.isNull()) { status->setText(QStringLiteral("No image yet.")); return; }
            lapseTimer->start(2000);
            lapseBtn->setText(QStringLiteral("Stop time-lapse"));
            status->setText(QStringLiteral("Time-lapse: one photo every 2 seconds."));
        }
    }

    void openImage()
    {
        const QString f = QFileDialog::getOpenFileName(this, QStringLiteral("Open image"), picturesDir(),
            QStringLiteral("Images (*.png *.jpg *.jpeg *.webp *.bmp)"));
        if (f.isEmpty()) return;
        QImage img(f);
        if (img.isNull()) { status->setText(QStringLiteral("Could not open that image.")); return; }
        current = img;
        shutterClosed = true;
        if (cameraOk) camera.stop();
        setCaptureButtons(true);
        updatePreview();
        status->setText(QStringLiteral("Image: %1").arg(f));
    }

    void askAi(bool scanFirst)
    {
        if (current.isNull()) { status->setText(QStringLiteral("No image yet.")); return; }
        Filter use = scanFirst ? Filter::Scan : filter;
        const QImage out = applyFilter(current, use);
        const QString tmp = QDir::tempPath() + QStringLiteral("/flux-camera-ai.png");
        if (!QImageWriter(tmp, "png").write(out)) { status->setText(QStringLiteral("Could not prepare image.")); return; }
        const QString prompt = scanFirst
            ? QStringLiteral("This is a document scan. Extract the text as clean plain lines.")
            : QStringLiteral("Describe this photo briefly and point out anything interesting.");
        auto *proc = new QProcess(this);
        const QString helper = QStringLiteral("/usr/bin/flux-ai-client");
        if (!QFileInfo::exists(helper)) {
            status->setText(QStringLiteral("Flux AI is not installed."));
            proc->deleteLater();
            return;
        }
        status->setText(QStringLiteral("Asking Flux AI..."));
        connect(proc, QOverload<int, QProcess::ExitStatus>::of(&QProcess::finished), this,
                [this, proc](int code, QProcess::ExitStatus) {
                    const QString outText = QString::fromUtf8(proc->readAllStandardOutput()).trimmed();
                    const QString errText = QString::fromUtf8(proc->readAllStandardError()).trimmed();
                    status->setText(code == 0 && !outText.isEmpty() ? outText : (errText.isEmpty() ? QStringLiteral("Flux AI returned nothing.") : errText));
                    proc->deleteLater();
                });
        proc->start(helper, {QStringLiteral("ask"), QStringLiteral("--action"), QStringLiteral("ask"),
                             QStringLiteral("--prompt"), prompt, QStringLiteral("--image"), tmp});
    }
};

int main(int argc, char **argv)
{
    QApplication app(argc, argv);
    QApplication::setApplicationName(QStringLiteral("flux-camera"));
    QApplication::setApplicationVersion(QStringLiteral("0.1.0"));
    QApplication::setOrganizationName(QStringLiteral("Flux"));
    app.setDesktopFileName(QStringLiteral("flux-camera"));
    const QStringList args = QApplication::arguments();
    if (args.contains(QStringLiteral("--version"))) {
        QTextStream(stdout) << "flux-camera 0.1.0\n";
        return 0;
    }
    if (args.contains(QStringLiteral("--list"))) {
        QTextStream(stdout) << "Flux Camera 0.1.0 - camera list\n";
        const QList<QCameraDevice> devices = QMediaDevices::videoInputs();
        if (devices.isEmpty()) QTextStream(stdout) << "  no camera found (the app still opens images)\n";
        for (const QCameraDevice &d : devices) QTextStream(stdout) << "  " << d.description() << "\n";
        return 0;
    }
    flux::theme::apply(app, QStringLiteral("camera"));
    CameraWindow w;
    w.show();
    return app.exec();
}
