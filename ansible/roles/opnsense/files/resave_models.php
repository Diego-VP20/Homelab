#!/usr/local/bin/php
<?php
/*
 * After merge_config.py: load every model we manage through OPNsense's own code, validate it
 * and save it back. This fills in defaults for fields the template leaves out (the generated
 * service configs read the raw XML, so a missing default = a broken config) and rejects bad
 * values before anything is reloaded. Exit 1 with the messages if a model doesn't validate.
 */
require_once('script/load_phalcon.php');

use OPNsense\Core\Config;

$models = [
    'OPNsense\Routing\Gateways',
    'OPNsense\Firewall\Alias',
    'OPNsense\Firewall\Filter',
    'OPNsense\Wireguard\General',
    'OPNsense\Wireguard\Client',
    'OPNsense\Wireguard\Server',
    'OPNsense\Unbound\Unbound',
    'OPNsense\Caddy\Caddy', // only once os-caddy is installed
    'OPNsense\NodeExporter\General', // only once os-node_exporter is installed
    'OPNsense\Syslog\Syslog',
];
$errors = 0;
foreach ($models as $cls) {
    if (!class_exists($cls)) {
        continue;
    }
    $mdl = new $cls();
    foreach ($mdl->performValidation(true) as $msg) {
        if (strpos($msg->getField(), '.__') !== false) {
            continue; // OPNsense's own generated aliases (__wan_network, ...) never validate
        }
        echo "$cls {$msg->getField()}: {$msg->getMessage()}\n";
        $errors++;
    }
    if ($errors == 0) {
        $mdl->serializeToConfig(false, true);
    }
}
if ($errors > 0) {
    exit(1);
}
Config::getInstance()->save();
