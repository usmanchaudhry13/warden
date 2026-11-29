
with Warden.Policy;

package body Warden.Gate with
  SPARK_Mode
is

   use type U16;

   -------------
   -- Inspect --
   -------------

   procedure Inspect
     (Input   : Byte_Array;
      Result  : out Verdict;
      Request : out Approved)
   is
      Header        : Modbus.Fields;
      Parsed        : Modbus.Validated_Request;
      Parse_Success : Boolean;
   begin
      Request := (Valid  => False,
                  Length => 0,
                  Data   => (others => 0));

      -- Check message size.
      if Input'Length < Modbus.Min_Message then
         Result := Too_Short;
         return;
      end if;

      if Input'Length > Modbus.Max_Message then
         Result := Too_Long;
         return;
      end if;

      -- Check protocol ID.
      Header := Modbus.Decode (Input);

      if Header.Protocol /= 0 then
         Result := Bad_Protocol;
         return;
      end if;

      -- Parse and structurally validate the complete request.
      Modbus.Parse (Input, Parse_Success, Parsed);

      if not Parse_Success then
         Result := Invalid_Message;
         return;
      end if;

      -- Apply the station security policy.
      if not Policy.Permits (Parsed) then
         Result := Denied;
         return;
      end if;

      -- Reconstruct the approved request using the canonical encoder.
      declare
         Encoded : constant Byte_Array := Modbus.Encode (Parsed);
      begin
         Request.Data (0 .. Encoded'Length - 1) := Encoded;
         Request.Length := Encoded'Length;
      end;

      Request.Valid := True;
      Result := Accepted;

   end Inspect;

end Warden.Gate;