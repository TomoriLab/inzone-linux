#include "WindowBlur.h"

#include "ext-background-effect-v1-client.h"
#include "kde-blur-client.h"
#include <QGuiApplication>
#include <QPlatformSurfaceEvent>
#include <QPointer>
#include <QQmlEngine>
#include <QQuickItem>
#include <QQuickWindow>
#include <QtGui/qpa/qplatformwindow_p.h>
#include <wayland-client.h>
#include <cstring>
#include <limits>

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
        if (manager)
            ext_background_effect_manager_v1_destroy(manager);
        if (legacyManager)
            org_kde_kwin_blur_manager_destroy(legacyManager);
        if (registry)
            wl_registry_destroy(registry);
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
        if (!registry) {
            compositor = platform->compositor();
            registry = wl_display_get_registry(platform->display());
            static const wl_registry_listener listener{globalAdded, globalRemoved};
            wl_registry_add_listener(registry, &listener, this);
        }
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
            if (legacyEffect && legacyManager && handle->surface())
                org_kde_kwin_blur_manager_unset(legacyManager, handle->surface());
            handle.clear();
        }
        releaseEffect();
    }

    static void globalAdded(void *data, wl_registry *registry, uint32_t name,
                            const char *interface, uint32_t)
    {
        auto *self = static_cast<WindowBlur *>(data);
        if (std::strcmp(interface, ext_background_effect_manager_v1_interface.name) == 0) {
            self->manager = static_cast<ext_background_effect_manager_v1 *>(
                wl_registry_bind(registry, name, &ext_background_effect_manager_v1_interface, 1));
            self->managerName = name;
            static const ext_background_effect_manager_v1_listener listener{capabilitiesChanged};
            ext_background_effect_manager_v1_add_listener(self->manager, &listener, self);
        } else if (std::strcmp(interface, org_kde_kwin_blur_manager_interface.name) == 0) {
            self->legacyManager = static_cast<org_kde_kwin_blur_manager *>(
                wl_registry_bind(registry, name, &org_kde_kwin_blur_manager_interface, 1));
            self->legacyName = name;
            self->updateEffect();
        }
    }

    static void globalRemoved(void *data, wl_registry *, uint32_t name)
    {
        auto *self = static_cast<WindowBlur *>(data);
        if (name == self->managerName) {
            self->managerName = 0;
            self->supportsBlur = false;
            ext_background_effect_manager_v1_destroy(self->manager);
            self->manager = nullptr;
        } else if (name == self->legacyName) {
            self->legacyName = 0;
            org_kde_kwin_blur_manager_destroy(self->legacyManager);
            self->legacyManager = nullptr;
        } else {
            return;
        }
        self->updateEffect();
    }

    static void capabilitiesChanged(void *data, ext_background_effect_manager_v1 *, uint32_t flags)
    {
        auto *self = static_cast<WindowBlur *>(data);
        self->supportsBlur = flags & EXT_BACKGROUND_EFFECT_MANAGER_V1_CAPABILITY_BLUR;
        self->updateEffect();
    }

    void releaseEffect()
    {
        if (effect)
            ext_background_effect_surface_v1_destroy(effect);
        if (legacyEffect)
            org_kde_kwin_blur_release(legacyEffect);
        effect = nullptr;
        legacyEffect = nullptr;
    }

    void updateEffect()
    {
        auto *surface = handle ? handle->surface() : nullptr;
        const bool useStandard = isEnabled() && surface && supportsBlur;
        const bool useLegacy = isEnabled() && surface && !manager && legacyManager;
        if (useStandard == bool(effect) && useLegacy == bool(legacyEffect))
            return;

        if (legacyEffect && legacyManager && surface)
            org_kde_kwin_blur_manager_unset(legacyManager, surface);
        releaseEffect();
        if (useStandard) {
            effect = ext_background_effect_manager_v1_get_background_effect(manager, surface);
            // The compositor clips this surface-local region on every resize and scale change.
            wl_region *region = wl_compositor_create_region(compositor);
            wl_region_add(region, 0, 0, std::numeric_limits<int32_t>::max(), std::numeric_limits<int32_t>::max());
            ext_background_effect_surface_v1_set_blur_region(effect, region);
            wl_region_destroy(region);
        } else if (useLegacy) {
            legacyEffect = org_kde_kwin_blur_manager_create(legacyManager, surface);
            // On the KDE protocol an empty region includes the whole surface.
            org_kde_kwin_blur_set_region(legacyEffect, nullptr);
            org_kde_kwin_blur_commit(legacyEffect);
        }
        if (target)
            target->update();
    }

    QPointer<QQuickWindow> target;
    QPointer<NativeWindow> handle;
    wl_registry *registry = nullptr;
    wl_compositor *compositor = nullptr;
    uint32_t managerName = 0;
    uint32_t legacyName = 0;
    ext_background_effect_manager_v1 *manager = nullptr;
    ext_background_effect_surface_v1 *effect = nullptr;
    org_kde_kwin_blur_manager *legacyManager = nullptr;
    org_kde_kwin_blur *legacyEffect = nullptr;
    bool supportsBlur = false;
};
}

void registerWindowBlur()
{
    QQuickWindow::setDefaultAlphaBuffer(true);
    qmlRegisterType<WindowBlur>("Inzone.Desktop", 1, 0, "WindowBlur");
}

#include "WindowBlur.moc"
