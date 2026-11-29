
package body Warden.Policy with
  SPARK_Mode
is

   function Permits
     (Request : Modbus.Validated_Request) return Boolean
   is
      Start_Address : constant Natural :=
        Natural (Modbus.Address (Request));

      Count : constant Natural :=
        Natural (Modbus.Quantity (Request));

   begin
      case Modbus.Function_Code (Request) is

         -- Read coils and discrete inputs: addresses 0 and 1.
         when Modbus.Read_Coils
            | Modbus.Read_Discrete_Inputs =>
            return Start_Address + Count <= 2;

         -- Read input registers: addresses 0 through 2.
         when Modbus.Read_Input_Registers =>
            return Start_Address + Count <= 3;

         -- Only existing holding registers 0 and 10.
         when Modbus.Read_Holding_Registers =>
            return
              (Start_Address = 0 and Count = 1)
              or else
              (Start_Address = 10 and Count = 1);

         -- Pump and valve commands.
         when Modbus.Write_Single_Coil =>
            return Start_Address <= 1;

         -- Pump speed: register 0, maximum 1000.
         when Modbus.Write_Single_Register =>
            return
              Start_Address = 0
              and then Natural (Modbus.Value (Request)) <= 1000;

         -- Block writes may only change pump speed.
         when Modbus.Write_Multiple_Registers =>
            return
              Start_Address = 0
              and then Count = 1
              and then
                Natural (Modbus.Register_Value (Request, 0)) <= 1000;

         when others =>
            return False;

      end case;
   end Permits;

end Warden.Policy;