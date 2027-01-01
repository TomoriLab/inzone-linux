#include "WindowBlur.h"

#include "InzoneBlur.h"
#include <QGuiApplication>
#include <QPlatformSurfaceEvent>
#include <QPointer>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QtGui/qpa/qplatformwindow_p.h>
#include <wayland-client.h>

namespace {
using NativeWindow = QNativeInterface::Private::QWaylandWindow;

class WindowBlur : public QQuickItem
{
    Q_OBJECT

public:
    WindowBlur()
    {
        connect(this, &QQuickItem::enabledChanged, this, &WindowBlur::updateEffect);
        connect(this, &QQuickItem::windowChanged, this, &WindowBlur::watchWindow);
    }

    ~WindowBlur() override
    {
        watchWindow(nullptr);
        inzone_blur_destroy(blur);
    }

private:
    void watchWindow(QQuickWindow *next)
    {
        if (target)
            target->removeEventFilter(this);
        detachHandle();
        target = next;
        if (!target)
            return;

        auto *platform = qGuiApp->nativeInterface<QNativeInterface::QWaylandApplication>();
        if (!platform)
            return;
        if (!blur)
            blur = inzone_blur_create(platform->display(), platform->compositor(),
                                      &wl_surface_interface, &wl_region_interface, this, repaint);
        target->installEventFilter(this);
        attachHandle();
    }

    bool eventFilter(QObject *object, QEvent *event) override
    {
        if (object == target && event->type() == QEvent::PlatformSurface) {
            auto *change = static_cast<QPlatformSurfaceEvent *>(event);
            if (change->surfaceEventType() == QPlatformSurfaceEvent::SurfaceCreated)
                attachHandle();
            else
                detachHandle();
        }
        return false;
    }

    void attachHandle()
    {
        if (handle || !target->handle())
            return;
        handle = target->nativeInterface<NativeWindow>();
        if (handle) {
            connect(handle, &NativeWindow::surfaceCreated, this, &WindowBlur::updateEffect);
            connect(handle, &NativeWindow::surfaceDestroyed, this, &WindowBlur::releaseEffect);
            updateEffect();
        }
    }

    void detachHandle()
    {
        if (handle) {
            disconnect(handle, nullptr, this, nullptr);
            if (handle->surface())
                inzone_blur_update(blur, handle->surface(), false);
            handle.clear();
        }
        releaseEffect();
    }

    static void repaint(void *owner)
    {
        auto *self = static_cast<WindowBlur *>(owner);
        if (self->target)
            self->target->update();
    }

    void releaseEffect()
    {
        inzone_blur_surface_destroyed(blur);
    }

    void updateEffect()
    {
        inzone_blur_update(blur, handle ? handle->surface() : nullptr, isEnabled());
    }

    QPointer<QQuickWindow> target;
    QPointer<NativeWindow> handle;
    void *blur = nullptr;
};
}

void registerWindowBlur()
{
    QQuickWindow::setDefaultAlphaBuffer(true);
    qmlRegisterType<WindowBlur>("Inzone.Desktop", 1, 0, "WindowBlur");
}

#include "WindowBlur.moc"
