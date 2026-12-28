DefinitionBlock ("Ps5Tpm2.aml", "SSDT", 2, "PS5WIN", "PS5TPM2 ", 1)
{
    External (\_SB, DeviceObj)
    Scope (\_SB)
    {
        Device (TPM0)
        {
            Name (_HID, "MSFT0101")
            Name (_CID, "MSFT0101")
            Name (_STR, Unicode ("PS5 Software TPM 2.0"))
            Method (_STA, 0, NotSerialized)
            {
                Return (0x0F)
            }
            Name (_CRS, ResourceTemplate ()
            {
                Memory32Fixed (ReadWrite, 0xFED40000, 0x00001000)
            })

            Method (_DSM, 4, Serialized, 0, UnknownObj, {BuffObj, IntObj, IntObj, PkgObj})
            {
                If (LEqual (Arg0, ToUUID ("cf8e16a5-c1e8-4e25-b712-4f54a96702c8")))
                {
                    Switch (ToInteger (Arg2))
                    {
                        Case (0)
                        {
                            Return (Buffer () { 0x03 })
                        }
                        Case (1)
                        {
                            Return (Package () { 0x01, Package () { 0x02, 0x00 } })
                        }
                    }
                    Return (Buffer () { 0x00 })
                }

                If (LEqual (Arg0, ToUUID ("3dddfaa6-361b-4eb4-a424-8d10089d1653")))
                {
                    Switch (ToInteger (Arg2))
                    {
                        Case (0)
                        {
                            Return (Buffer () { 0xFF, 0x01 })
                        }
                        Case (1)
                        {
                            Return ("1.3")
                        }
                        Case (2)
                        {
                            Return (0x01)
                        }
                        Case (3)
                        {
                            Return (Package (0x02) { 0x00, 0x00 })
                        }
                        Case (4)
                        {
                            Return (0x02)
                        }
                        Case (5)
                        {
                            Return (Package (0x03) { 0x00, 0x00, 0x00 })
                        }
                        Case (6)
                        {
                            Return (0x03)
                        }
                        Case (7)
                        {
                            Return (0x01)
                        }
                        Case (8)
                        {
                            Return (0x00)
                        }
                    }
                    Return (0x01)
                }

                If (LEqual (Arg0, ToUUID ("376054ed-cc13-4675-901c-4756d7f2d45d")))
                {
                    Switch (ToInteger (Arg2))
                    {
                        Case (0)
                        {
                            Return (Buffer () { 0x03 })
                        }
                        Case (1)
                        {
                            Return (0x00)
                        }
                    }
                    Return (0x01)
                }

                Return (Buffer () { 0x00 })
            }
        }
    }
}
