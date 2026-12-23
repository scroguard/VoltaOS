#pragma once
// MaintenanceManager — vehicle service schedule, odometer tracking, and due-soon reminders.
// Persists JSON atomically to ~/.local/share/volta_os/maintenance.json.
#include <QObject>
#include <QVariantList>
#include <QVariantMap>
#include <QString>
#include <QList>

class MaintenanceManager : public QObject
{
    Q_OBJECT
    Q_PROPERTY(QString vehicleName READ vehicleName NOTIFY changed)
    Q_PROPERTY(double odometerMiles READ odometerMiles NOTIFY changed)
    Q_PROPERTY(int reminderThresholdMiles READ reminderThresholdMiles NOTIFY changed)
    Q_PROPERTY(bool autoTrackMileage READ autoTrackMileage NOTIFY changed)
    Q_PROPERTY(QVariantList items READ items NOTIFY changed)
    Q_PROPERTY(QVariantList alerts READ alerts NOTIFY changed)
    Q_PROPERTY(int overdueCount READ overdueCount NOTIFY changed)
    Q_PROPERTY(int dueSoonCount READ dueSoonCount NOTIFY changed)
    Q_PROPERTY(int alertCount READ alertCount NOTIFY changed)
    Q_PROPERTY(QString alertTitle READ alertTitle NOTIFY changed)
    Q_PROPERTY(QString alertSubtitle READ alertSubtitle NOTIFY changed)

public:
    struct HistoryEntry {
        QString date;     // YYYY-MM-DD
        double  miles = 0.0;
        QString notes;
    };

    struct ServiceItem {
        QString id;
        QString name;
        QString category;
        QString defaultHint;
        int     defaultIntervalMiles = 5000;
        int     defaultIntervalMonths = 0;

        int     intervalMiles = 5000;
        int     intervalMonths = 0;
        bool    hasLastService = false;
        double  lastServiceMiles = 0.0;
        QString lastServiceDate;   // YYYY-MM-DD (optional)
        QString notes;
        QList<HistoryEntry> history;
    };

    explicit MaintenanceManager(QObject *parent = nullptr);

    QString vehicleName() const { return m_vehicleName; }
    double odometerMiles() const { return m_odometerMiles; }
    int reminderThresholdMiles() const { return m_reminderThresholdMiles; }
    bool autoTrackMileage() const { return m_autoTrackMileage; }

    QVariantList items() const { return m_cachedItems; }
    QVariantList alerts() const { return m_cachedAlerts; }
    int overdueCount() const { return m_overdueCount; }
    int dueSoonCount() const { return m_dueSoonCount; }
    int alertCount() const { return m_overdueCount + m_dueSoonCount; }
    QString alertTitle() const { return m_alertTitle; }
    QString alertSubtitle() const { return m_alertSubtitle; }

    Q_INVOKABLE void setVehicleName(const QString &name);
    Q_INVOKABLE void setOdometer(double miles);
    Q_INVOKABLE void addDistanceMiles(double deltaMiles);
    Q_INVOKABLE void setReminderThreshold(int miles);
    Q_INVOKABLE void setAutoTrackMileage(bool enabled);

    Q_INVOKABLE void updateItem(const QString &id,
                                int intervalMiles,
                                int intervalMonths,
                                bool hasLastService,
                                double lastServiceMiles,
                                const QString &lastServiceDate,
                                const QString &notes);

    Q_INVOKABLE void logServiceDone(const QString &id,
                                    double miles,
                                    const QString &dateIso,
                                    const QString &notes);

    Q_INVOKABLE void deleteHistoryEntry(const QString &id, int index);
    Q_INVOKABLE void resetItemDefaults(const QString &id);
    Q_INVOKABLE void resetAllDefaults();
    Q_INVOKABLE QString todayIso() const;
    Q_INVOKABLE void flush();

signals:
    void changed();
    void reminderTriggered(const QString &title, const QString &subtitle, bool hasOverdue);

private:
    static QString storagePath();
    static QList<ServiceItem> defaultItems();
    void load();
    void save();
    void recompute(bool checkEscalation);
    ServiceItem *findItem(const QString &id);

    QString m_vehicleName = QStringLiteral("2007 Chevrolet Tahoe (GMT900)");
    double  m_odometerMiles = 0.0;
    double  m_lastSavedOdometer = 0.0;
    int     m_reminderThresholdMiles = 250;
    bool    m_autoTrackMileage = true;
    QList<ServiceItem> m_items;

    // Cached computed state for QML bindings
    QVariantList m_cachedItems;
    QVariantList m_cachedAlerts;
    int m_overdueCount = 0;
    int m_dueSoonCount = 0;
    QString m_alertTitle;
    QString m_alertSubtitle;
    QString m_lastAlertSignature;
};
