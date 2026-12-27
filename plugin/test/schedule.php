<?php

/*
 * Time of the daily backup: cron job, nightly remote backup and input validation.
 * Runs the plugin's actual code on top of minimal stand-ins for the OPNsense classes. The outcome depends on where
 * the code runs, so scripts/test-php.sh calls this file both on the command line and through a web server.
 */

namespace OPNsense\Base {
    class Field
    {
        public function __construct(private string $value)
        {
        }
        public function isEmpty()
        {
            return $this->value === '' || $this->value === '0';
        }
        public function __toString()
        {
            return $this->value;
        }
    }
    class BaseModel
    {
        public static $settings = [];
        public $enabled;
        public $backuptime;
        public function __construct()
        {
            foreach (self::$settings as $name => $value) {
                $this->$name = new Field($value);
            }
        }
    }
}

namespace OPNsense\Backup {
    class Base
    {
    }
    interface IBackupProvider
    {
    }
}

namespace {
    use OPNsense\Backup\ProtonDrive;
    use OPNsense\Base\BaseModel;

    $src = dirname(__DIR__) . '/src';
    $model = "{$src}/opnsense/mvc/app/models/OPNsense/ProtonDriveBackup/ProtonDriveBackup";
    require "{$model}.php";
    require "{$src}/opnsense/mvc/app/library/OPNsense/Backup/ProtonDrive.php";
    require "{$src}/etc/inc/plugins.inc.d/protondrivebackup.inc";

    $checks = 0;
    $failures = [];
    $check = function ($label, $actual, $expected) use (&$checks, &$failures) {
        $checks++;
        if ($actual !== $expected) {
            $failures[] = sprintf('%s: got %s, expected %s', $label, json_encode($actual), json_encode($expected));
        }
    };

    /* enabled, time, [minute, hour] of the plugin's own job, part of the nightly remote backup */
    $cases = [
        ['0', '', null, false],
        ['0', '03:30', null, false],
        ['1', '', null, true],
        ['1', '03:30', [30, 3], false],
        ['1', '3:05', [5, 3], false],
        ['1', '00:00', [0, 0], false],
        ['1', '23:59', [59, 23], false],
    ];
    $command = '/usr/local/sbin/configctl -d protondrivebackup backup';
    foreach ($cases as [$enabled, $time, $schedule, $nightly]) {
        BaseModel::$settings = ['enabled' => $enabled, 'backuptime' => $time];
        $label = "enabled={$enabled} time=\"{$time}\"";
        $jobs = $schedule === null ? [] : [['autocron' => [$command, ...$schedule]]];
        $check("cron job, {$label}", protondrivebackup_cron(), $jobs);
        /* the backups page always has to see whether the plugin is enabled, even with a time of its own */
        $expected = PHP_SAPI === 'cli' ? $nightly : $enabled === '1';
        $check("isEnabled, {$label}", (new ProtonDrive())->isEnabled(), $expected);
    }

    /* no XML extension needed: it is a separate package on some systems */
    preg_match('#<backuptime .*?<Mask>(.*?)</Mask>#s', file_get_contents("{$model}.xml"), $match);
    $mask = $match[1];
    foreach (['00:00', '3:30', '03:30', '19:59', '23:59'] as $time) {
        $check("accepted, {$time}", preg_match($mask, $time), 1);
    }
    foreach (['24:00', '12:60', '3h30', '0330', '03:3', '-1:00', '* *', '03:30; rm'] as $time) {
        $check("rejected, {$time}", preg_match($mask, $time), 0);
    }

    foreach ($failures as $failure) {
        echo "FAILED {$failure}\n";
    }
    printf("%s: %d checks, %d failed\n", PHP_SAPI, $checks, count($failures));
    if (PHP_SAPI === 'cli') {
        exit($failures ? 1 : 0);
    }
}
