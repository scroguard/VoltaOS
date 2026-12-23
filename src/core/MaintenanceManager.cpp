#include "MaintenanceManager.h"

#include <QDate>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QSaveFile>
#include <QStringList>
#include <QtMath>
#include <algorithm>
#include <cmath>

namespace {
constexpr double kMaxOdometerMiles = 2000000.0;
constexpr int kMinIntervalMiles = 100;
constexpr int kMaxIntervalMiles = 250000;
constexpr int kMinReminderMiles = 10;
constexpr int kMaxReminderMiles = 10000;
constexpr int kTimeWarningDays = 14;

QString formatNumber(double v)
{
    const qint64 n = qRound64(v);
    QString s = QString::number(qAbs(n));
    for (int i = s.size() - 3; i > 0; i -= 3)
        s.insert(i, QLatin1Char(','));
    if (n < 0) s.prepend(QLatin1Char('-'));
    return s;
}

QString sanitizeIsoDate(const QString &raw)
{
    const QString trimmed = raw.trimmed();
    if (trimmed.isEmpty()) return {};
    const QDate d = QDate::fromString(trimmed, Qt::ISODate);
    return d.isValid() ? d.toString(Qt::ISODate) : QString();
}
} // namespace

MaintenanceManager::MaintenanceManager(QObject *parent)
    : QObject(parent)
{
    m_items = defaultItems();
    load();
    recompute(false);
}

QString MaintenanceManager::storagePath()
{
    return QDir::homePath() + QStringLiteral("/.local/share/volta_os/maintenance.json");
}

QList<MaintenanceManager::ServiceItem> MaintenanceManager::defaultItems()
{
    QList<ServiceItem> list;

    ServiceItem oil;
    oil.id = QStringLiteral("oil");
    oil.name = QStringLiteral("Oil & Filter Change");
    oil.category = QStringLiteral("oil");
    oil.defaultHint = QStringLiteral("GMT900 5.3L/4.8L/6.0L best practice: 5,000 mi or 6 mo (5W-30 full synthetic + ACDelco PF48)");
    oil.defaultIntervalMiles = 5000;
    oil.defaultIntervalMonths = 6;
    oil.intervalMiles = oil.defaultIntervalMiles;
    oil.intervalMonths = oil.defaultIntervalMonths;
    list << oil;

    ServiceItem trans;
    trans.id = QStringLiteral("transmission");
    trans.name = QStringLiteral("Transmission Fluid & Filter");
    trans.category = QStringLiteral("transmission");
    trans.defaultHint = QStringLiteral("GM severe/towing schedule & 4L60E best practice: 50,000 mi or 48 mo (Dexron VI + pan filter)");
    trans.defaultIntervalMiles = 50000;
    trans.defaultIntervalMonths = 48;
    trans.intervalMiles = trans.defaultIntervalMiles;
    trans.intervalMonths = trans.defaultIntervalMonths;
    list << trans;

    ServiceItem tires;
    tires.id = QStringLiteral("tires");
    tires.name = QStringLiteral("Tire Rotation");
    tires.category = QStringLiteral("tires");
    tires.defaultHint = QStringLiteral("GM owner's manual specification: rotate every 7,500 mi (check tread depth & 32-35 PSI)");
    tires.defaultIntervalMiles = 7500;
    tires.defaultIntervalMonths = 12;
    tires.intervalMiles = tires.defaultIntervalMiles;
    tires.intervalMonths = tires.defaultIntervalMonths;
    list << tires;

    ServiceItem brakes;
    brakes.id = QStringLiteral("brakes");
    brakes.name = QStringLiteral("Brake Service & Pads");
    brakes.category = QStringLiteral("brakes");
    brakes.defaultHint = QStringLiteral("Full-size SUV best practice: inspect/replace pads & check rotors/fluid every 40,000 mi");
    brakes.defaultIntervalMiles = 40000;
    brakes.defaultIntervalMonths = 36;
    brakes.intervalMiles = brakes.defaultIntervalMiles;
    brakes.intervalMonths = brakes.defaultIntervalMonths;
    list << brakes;

    ServiceItem coolant;
    coolant.id = QStringLiteral("coolant");
    coolant.name = QStringLiteral("Coolant Flush");
    coolant.category = QStringLiteral("coolant");
    coolant.defaultHint = QStringLiteral("Dex-Cool best practice on GMT900: flush every 50,000 mi or 5 years (60 mo)");
    coolant.defaultIntervalMiles = 50000;
    coolant.defaultIntervalMonths = 60;
    coolant.intervalMiles = coolant.defaultIntervalMiles;
    coolant.intervalMonths = coolant.defaultIntervalMonths;
    list << coolant;

    return list;
}

MaintenanceManager::ServiceItem *MaintenanceManager::findItem(const QString &id)
{
    for (ServiceItem &item : m_items) {
        if (item.id == id) return &item;
    }
    return nullptr;
}

void MaintenanceManager::load()
{
    QFile f(storagePath());
    if (!f.exists() || !f.open(QIODevice::ReadOnly)) return;

    QJsonParseError err;
    const QJsonDocument doc = QJsonDocument::fromJson(f.readAll(), &err);
    if (err.error != QJsonParseError::NoError || !doc.isObject()) {
        qWarning() << "[maintenance] failed to parse" << storagePath() << err.errorString();
        return;
    }

    const QJsonObject root = doc.object();
    if (root.contains(QStringLiteral("vehicleName"))) {
        const QString vn = root.value(QStringLiteral("vehicleName")).toString().trimmed();
        if (!vn.isEmpty()) m_vehicleName = vn;
    }
    m_odometerMiles = qBound(0.0, root.value(QStringLiteral("odometerMiles")).toDouble(0.0), kMaxOdometerMiles);
    m_lastSavedOdometer = m_odometerMiles;
    m_reminderThresholdMiles = qBound(kMinReminderMiles,
                                      root.value(QStringLiteral("reminderThresholdMiles")).toInt(250),
                                      kMaxReminderMiles);
    m_autoTrackMileage = root.value(QStringLiteral("autoTrackMileage")).toBool(true);

    const QJsonArray arr = root.value(QStringLiteral("items")).toArray();
    for (const QJsonValue &val : arr) {
        if (!val.isObject()) continue;
        const QJsonObject o = val.toObject();
        const QString id = o.value(QStringLiteral("id")).toString();
        ServiceItem *item = findItem(id);
        if (!item) continue;

        item->intervalMiles = qBound(kMinIntervalMiles,
                                     o.value(QStringLiteral("intervalMiles")).toInt(item->defaultIntervalMiles),
                                     kMaxIntervalMiles);
        item->intervalMonths = qBound(0,
                                      o.value(QStringLiteral("intervalMonths")).toInt(item->defaultIntervalMonths),
                                      120);
        item->hasLastService = o.value(QStringLiteral("hasLastService")).toBool(false);
        item->lastServiceMiles = qBound(0.0, o.value(QStringLiteral("lastServiceMiles")).toDouble(0.0), kMaxOdometerMiles);
        item->lastServiceDate = sanitizeIsoDate(o.value(QStringLiteral("lastServiceDate")).toString());
        item->notes = o.value(QStringLiteral("notes")).toString();

        item->history.clear();
        const QJsonArray hist = o.value(QStringLiteral("history")).toArray();
        for (const QJsonValue &hv : hist) {
            if (!hv.isObject()) continue;
            const QJsonObject ho = hv.toObject();
            HistoryEntry e;
            e.date = sanitizeIsoDate(ho.value(QStringLiteral("date")).toString());
            e.miles = qBound(0.0, ho.value(QStringLiteral("miles")).toDouble(0.0), kMaxOdometerMiles);
            e.notes = ho.value(QStringLiteral("notes")).toString();
            item->history.append(e);
        }
    }
}

void MaintenanceManager::save()
{
    const QString path = storagePath();
    QDir().mkpath(QFileInfo(path).absolutePath());

    QJsonObject root;
    root[QStringLiteral("version")] = 1;
    root[QStringLiteral("vehicleName")] = m_vehicleName;
    root[QStringLiteral("odometerMiles")] = std::round(m_odometerMiles * 100.0) / 100.0;
    root[QStringLiteral("reminderThresholdMiles")] = m_reminderThresholdMiles;
    root[QStringLiteral("autoTrackMileage")] = m_autoTrackMileage;

    QJsonArray arr;
    for (const ServiceItem &item : m_items) {
        QJsonObject o;
        o[QStringLiteral("id")] = item.id;
        o[QStringLiteral("intervalMiles")] = item.intervalMiles;
        o[QStringLiteral("intervalMonths")] = item.intervalMonths;
        o[QStringLiteral("hasLastService")] = item.hasLastService;
        o[QStringLiteral("lastServiceMiles")] = std::round(item.lastServiceMiles * 10.0) / 10.0;
        o[QStringLiteral("lastServiceDate")] = item.lastServiceDate;
        o[QStringLiteral("notes")] = item.notes;

        QJsonArray hist;
        for (const HistoryEntry &h : item.history) {
            QJsonObject ho;
            ho[QStringLiteral("date")] = h.date;
            ho[QStringLiteral("miles")] = std::round(h.miles * 10.0) / 10.0;
            ho[QStringLiteral("notes")] = h.notes;
            hist.append(ho);
        }
        o[QStringLiteral("history")] = hist;
        arr.append(o);
    }
    root[QStringLiteral("items")] = arr;

    QSaveFile sf(path);
    if (!sf.open(QIODevice::WriteOnly)) {
        qWarning() << "[maintenance] could not open for writing:" << path << sf.errorString();
        return;
    }
    sf.write(QJsonDocument(root).toJson(QJsonDocument::Indented));
    if (!sf.commit()) {
        qWarning() << "[maintenance] atomic commit failed:" << path << sf.errorString();
        return;
    }
    m_lastSavedOdometer = m_odometerMiles;
}

void MaintenanceManager::recompute(bool checkEscalation)
{
    const QDate today = QDate::currentDate();
    QVariantList builtItems;
    QVariantList builtAlerts;
    int overdue = 0;
    int dueSoon = 0;
    QStringList sigParts;
    QStringList overdueNames;
    QStringList dueSoonNames;

    for (const ServiceItem &item : m_items) {
        QVariantMap m;
        m[QStringLiteral("id")] = item.id;
        m[QStringLiteral("name")] = item.name;
        m[QStringLiteral("category")] = item.category;
        m[QStringLiteral("defaultHint")] = item.defaultHint;
        m[QStringLiteral("defaultIntervalMiles")] = item.defaultIntervalMiles;
        m[QStringLiteral("defaultIntervalMonths")] = item.defaultIntervalMonths;
        m[QStringLiteral("intervalMiles")] = item.intervalMiles;
        m[QStringLiteral("intervalMonths")] = item.intervalMonths;
        m[QStringLiteral("hasLastService")] = item.hasLastService;
        m[QStringLiteral("lastServiceMiles")] = qRound(item.lastServiceMiles);
        m[QStringLiteral("lastServiceDate")] = item.lastServiceDate;
        m[QStringLiteral("notes")] = item.notes;

        QVariantList histList;
        for (const HistoryEntry &h : item.history) {
            QVariantMap hm;
            hm[QStringLiteral("date")] = h.date;
            hm[QStringLiteral("miles")] = qRound(h.miles);
            hm[QStringLiteral("notes")] = h.notes;
            histList.append(hm);
        }
        m[QStringLiteral("history")] = histList;

        // Compute mileage & date status
        QString status = QStringLiteral("setup");
        QString statusText;
        double nextDueMiles = 0.0;
        double milesSince = 0.0;
        double milesRemaining = 0.0;
        double progressPct = 0.0;
        QString nextDueDate;
        int daysRemaining = 999999;
        bool hasDateDue = false;
        bool overdueByDate = false;
        bool soonByDate = false;

        if (item.hasLastService && !item.lastServiceDate.isEmpty() && item.intervalMonths > 0) {
            const QDate lastD = QDate::fromString(item.lastServiceDate, Qt::ISODate);
            if (lastD.isValid()) {
                const QDate dueD = lastD.addMonths(item.intervalMonths);
                nextDueDate = dueD.toString(Qt::ISODate);
                daysRemaining = int(today.daysTo(dueD));
                hasDateDue = true;
                if (daysRemaining <= 0) overdueByDate = true;
                else if (daysRemaining <= kTimeWarningDays) soonByDate = true;
            }
        }

        const bool hasMileageBaseline = item.hasLastService && m_odometerMiles > 0.0;
        if (!item.hasLastService) {
            status = QStringLiteral("setup");
            statusText = QStringLiteral("Enter last service");
        } else if (m_odometerMiles <= 0.0) {
            nextDueMiles = item.lastServiceMiles + item.intervalMiles;
            if (overdueByDate) {
                status = QStringLiteral("overdue");
                statusText = QStringLiteral("Overdue by %1 d").arg(-daysRemaining);
            } else if (soonByDate) {
                status = QStringLiteral("due_soon");
                statusText = QStringLiteral("Due in %1 d").arg(daysRemaining);
            } else {
                status = QStringLiteral("setup");
                statusText = QStringLiteral("Set odometer");
            }
        } else {
            nextDueMiles = item.lastServiceMiles + item.intervalMiles;
            milesSince = m_odometerMiles - item.lastServiceMiles;
            milesRemaining = nextDueMiles - m_odometerMiles;
            progressPct = qBound(0.0, milesSince / qMax(1, item.intervalMiles), 1.0);

            if (milesRemaining <= 0.0) {
                status = QStringLiteral("overdue");
                statusText = QStringLiteral("Overdue by %1 mi").arg(formatNumber(-milesRemaining));
            } else if (overdueByDate) {
                status = QStringLiteral("overdue");
                statusText = QStringLiteral("Overdue by %1 d").arg(-daysRemaining);
            } else if (milesRemaining <= m_reminderThresholdMiles) {
                status = QStringLiteral("due_soon");
                statusText = QStringLiteral("Due in %1 mi").arg(formatNumber(milesRemaining));
            } else if (soonByDate) {
                status = QStringLiteral("due_soon");
                statusText = QStringLiteral("Due in %1 d").arg(daysRemaining);
            } else {
                status = QStringLiteral("ok");
                statusText = QStringLiteral("%1 mi left").arg(formatNumber(milesRemaining));
            }
        }

        m[QStringLiteral("hasMileageBaseline")] = hasMileageBaseline;
        m[QStringLiteral("nextDueMiles")] = qRound(nextDueMiles);
        m[QStringLiteral("milesSinceService")] = qRound(milesSince);
        m[QStringLiteral("milesRemaining")] = qRound(milesRemaining);
        m[QStringLiteral("progressPct")] = progressPct;
        m[QStringLiteral("nextDueDate")] = nextDueDate;
        m[QStringLiteral("hasDateDue")] = hasDateDue;
        m[QStringLiteral("daysRemaining")] = daysRemaining;
        m[QStringLiteral("status")] = status;
        m[QStringLiteral("statusText")] = statusText;

        if (status == QLatin1String("overdue")) {
            ++overdue;
            overdueNames << item.name;
            sigParts << (item.id + QStringLiteral(":overdue"));
            builtAlerts.append(m);
        } else if (status == QLatin1String("due_soon")) {
            ++dueSoon;
            dueSoonNames << item.name;
            sigParts << (item.id + QStringLiteral(":due_soon"));
            builtAlerts.append(m);
        }

        builtItems.append(m);
    }

    // Sort alerts: overdue first, then smallest milesRemaining
    std::sort(builtAlerts.begin(), builtAlerts.end(), [](const QVariant &a, const QVariant &b) {
        const QVariantMap ma = a.toMap();
        const QVariantMap mb = b.toMap();
        const bool oa = ma.value(QStringLiteral("status")).toString() == QLatin1String("overdue");
        const bool ob = mb.value(QStringLiteral("status")).toString() == QLatin1String("overdue");
        if (oa != ob) return oa;
        return ma.value(QStringLiteral("milesRemaining")).toInt()
             < mb.value(QStringLiteral("milesRemaining")).toInt();
    });

    m_cachedItems = builtItems;
    m_cachedAlerts = builtAlerts;
    m_overdueCount = overdue;
    m_dueSoonCount = dueSoon;

    if (overdue + dueSoon == 0) {
        m_alertTitle.clear();
        m_alertSubtitle.clear();
    } else if (overdue + dueSoon == 1) {
        const QVariantMap first = builtAlerts.first().toMap();
        m_alertTitle = overdue > 0
            ? QStringLiteral("Service Overdue: %1").arg(first.value(QStringLiteral("name")).toString())
            : QStringLiteral("Service Due Soon: %1").arg(first.value(QStringLiteral("name")).toString());
        m_alertSubtitle = first.value(QStringLiteral("statusText")).toString();
    } else {
        m_alertTitle = overdue > 0
            ? QStringLiteral("%1 Service%2 Overdue").arg(overdue).arg(overdue == 1 ? QString() : QStringLiteral("s"))
            : QStringLiteral("%1 Upcoming Services").arg(dueSoon);
        QStringList combined = overdueNames;
        combined.append(dueSoonNames);
        m_alertSubtitle = combined.join(QStringLiteral(" · "));
    }

    const QString sig = sigParts.join(QLatin1Char(','));
    const bool escalated = checkEscalation && !sig.isEmpty() && sig != m_lastAlertSignature
                           && (overdue + dueSoon > 0);
    m_lastAlertSignature = sig;

    emit changed();
    if (escalated) {
        emit reminderTriggered(m_alertTitle, m_alertSubtitle, overdue > 0);
    }
}

void MaintenanceManager::setVehicleName(const QString &name)
{
    const QString trimmed = name.trimmed();
    if (trimmed.isEmpty() || trimmed == m_vehicleName) return;
    m_vehicleName = trimmed;
    save();
    recompute(false);
}

void MaintenanceManager::setOdometer(double miles)
{
    const double clamped = qBound(0.0, miles, kMaxOdometerMiles);
    if (qFuzzyCompare(clamped + 1.0, m_odometerMiles + 1.0)) return;
    m_odometerMiles = clamped;
    save();
    recompute(true);
}

void MaintenanceManager::addDistanceMiles(double deltaMiles)
{
    if (!m_autoTrackMileage) return;
    // Guard against GPS jumps or clock hiccups (> 2 miles in one tick)
    if (deltaMiles <= 0.0 || deltaMiles > 2.0) return;
    if (m_odometerMiles <= 0.0) return; // Don't auto-increment from 0 before user sets real odometer

    const int prevWhole = qFloor(m_odometerMiles);
    m_odometerMiles = qMin(kMaxOdometerMiles, m_odometerMiles + deltaMiles);
    const int nextWhole = qFloor(m_odometerMiles);

    // Save to disk every >= 1.0 mile to avoid excessive flash writes
    if (m_odometerMiles - m_lastSavedOdometer >= 1.0) {
        save();
    }
    if (nextWhole != prevWhole) {
        recompute(true);
    }
}

void MaintenanceManager::setReminderThreshold(int miles)
{
    const int clamped = qBound(kMinReminderMiles, miles, kMaxReminderMiles);
    if (clamped == m_reminderThresholdMiles) return;
    m_reminderThresholdMiles = clamped;
    save();
    recompute(false);
}

void MaintenanceManager::setAutoTrackMileage(bool enabled)
{
    if (enabled == m_autoTrackMileage) return;
    m_autoTrackMileage = enabled;
    save();
    recompute(false);
}

void MaintenanceManager::updateItem(const QString &id,
                                    int intervalMiles,
                                    int intervalMonths,
                                    bool hasLastService,
                                    double lastServiceMiles,
                                    const QString &lastServiceDate,
                                    const QString &notes)
{
    ServiceItem *item = findItem(id);
    if (!item) return;

    item->intervalMiles = qBound(kMinIntervalMiles, intervalMiles, kMaxIntervalMiles);
    item->intervalMonths = qBound(0, intervalMonths, 120);
    item->hasLastService = hasLastService;
    item->lastServiceMiles = hasLastService ? qBound(0.0, lastServiceMiles, kMaxOdometerMiles) : 0.0;
    item->lastServiceDate = hasLastService ? sanitizeIsoDate(lastServiceDate) : QString();
    item->notes = notes.trimmed();

    save();
    recompute(false);
}

void MaintenanceManager::logServiceDone(const QString &id,
                                        double miles,
                                        const QString &dateIso,
                                        const QString &notes)
{
    ServiceItem *item = findItem(id);
    if (!item) return;

    const double clampedMiles = qBound(0.0, miles, kMaxOdometerMiles);
    QString cleanDate = sanitizeIsoDate(dateIso);
    if (cleanDate.isEmpty()) cleanDate = todayIso();
    const QString cleanNotes = notes.trimmed();

    // If the logged service mileage is higher than current odometer, bump odometer to match
    if (clampedMiles > m_odometerMiles) {
        m_odometerMiles = clampedMiles;
    }

    item->hasLastService = true;
    item->lastServiceMiles = clampedMiles;
    item->lastServiceDate = cleanDate;
    if (!cleanNotes.isEmpty()) item->notes = cleanNotes;

    HistoryEntry entry;
    entry.date = cleanDate;
    entry.miles = clampedMiles;
    entry.notes = cleanNotes;
    item->history.prepend(entry);
    while (item->history.size() > 50) item->history.removeLast();

    save();
    recompute(false);
}

void MaintenanceManager::deleteHistoryEntry(const QString &id, int index)
{
    ServiceItem *item = findItem(id);
    if (!item || index < 0 || index >= item->history.size()) return;
    item->history.removeAt(index);
    save();
    recompute(false);
}

void MaintenanceManager::resetItemDefaults(const QString &id)
{
    ServiceItem *item = findItem(id);
    if (!item) return;
    item->intervalMiles = item->defaultIntervalMiles;
    item->intervalMonths = item->defaultIntervalMonths;
    save();
    recompute(false);
}

void MaintenanceManager::resetAllDefaults()
{
    m_reminderThresholdMiles = 250;
    for (ServiceItem &item : m_items) {
        item.intervalMiles = item.defaultIntervalMiles;
        item.intervalMonths = item.defaultIntervalMonths;
    }
    save();
    recompute(false);
}

QString MaintenanceManager::todayIso() const
{
    return QDate::currentDate().toString(Qt::ISODate);
}

void MaintenanceManager::flush()
{
    if (!qFuzzyCompare(m_odometerMiles + 1.0, m_lastSavedOdometer + 1.0)) {
        save();
    }
}
