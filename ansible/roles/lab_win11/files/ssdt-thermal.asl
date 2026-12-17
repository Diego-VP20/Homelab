/*
 * ACPI thermal zone for lab-win11 (roles/lab_win11), loaded with `-acpitable file=`.
 * QEMU has no thermal zone, so MSAcpi_ThermalZoneTemperature is empty, a common VM check.
 * This one reports a steady 41.5 C (temperatures are in tenths of a kelvin).
 * Rebuild after editing: iasl -p ssdt-thermal ssdt-thermal.asl  (Debian package acpica-tools)
 */
DefinitionBlock ("", "SSDT", 2, "DELL  ", "CBX3    ", 0x00000001)
{
    Scope (\_TZ)
    {
        ThermalZone (THM0)
        {
            Method (_TMP, 0, Serialized) { Return (3147) }
            Method (_CRT, 0, Serialized) { Return (3732) }
            Name (_TZP, 100)
        }
    }
}
