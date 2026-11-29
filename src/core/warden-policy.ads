
--  The policy: what this station allows.
--
--  Modbus.Parse checks whether a request is structurally valid.
--  This package decides whether the station permits that request.

with Warden.Modbus;

package Warden.Policy with
  SPARK_Mode
is

   function Permits (Request : Modbus.Validated_Request) return Boolean
     with
       Global => null,
       Pre => Modbus.Is_Valid (Request);


end Warden.Policy;