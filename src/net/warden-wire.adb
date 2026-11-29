with Ada.Real_Time; use Ada.Real_Time;
with Ada.Streams; use Ada.Streams;
with GNAT.Sockets; use GNAT.Sockets;

with Warden.Modbus;
with Warden.Settings;

package body Warden.Wire with
  SPARK_Mode => Off
is

   Listener   : Socket_Type := No_Socket;
   Client     : Socket_Type := No_Socket;
   Controller : Socket_Type := No_Socket;

   --  A client must deliver one complete Modbus/TCP frame within this
   --  deadline. The deadline covers both the MBAP header and its payload.
   Request_Timeout : constant Time_Span := Milliseconds (2_000);

   procedure Close (S : in out Socket_Type) is
   begin
      if S /= No_Socket then
         begin
            Close_Socket (S);
         exception
            when Socket_Error =>
               null;
         end;
         S := No_Socket;
      end if;
   end Close;

   --  Read exactly Buffer'Length bytes, allowing TCP to split them across
   --  any number of Receive_Socket calls. Check_Selector enforces one
   --  deadline for the whole frame, rather than restarting a timeout after
   --  every byte (which would allow a slow client to hold the slot forever).
   procedure Receive_Exact
     (S        : Socket_Type;
      Buffer   : in out Stream_Element_Array;
      Deadline : Ada.Real_Time.Time;
      Success  : out Boolean)
   is
      Next : Stream_Element_Offset := Buffer'First;
      Last : Stream_Element_Offset;
   begin
      Success := False;

      while Next <= Buffer'Last loop
         declare
            Remaining : constant Duration :=
              To_Duration (Deadline - Clock);
            Read_Set  : Socket_Set_Type;
            Write_Set : Socket_Set_Type;
            Status    : Selector_Status;
         begin
            if Remaining <= 0.0 then
               return;
            end if;

            Set (Read_Set, S);
            Check_Selector
              (Selector     => Null_Selector,
               R_Socket_Set => Read_Set,
               W_Socket_Set => Write_Set,
               Status       => Status,
               Timeout      => Selector_Duration (Remaining));

            if Status /= Completed then
               return;
            end if;
         end;

         Receive_Socket (S, Buffer (Next .. Buffer'Last), Last);

         --  Last = Next - 1 means the peer closed the connection.
         if Last < Next then
            return;
         end if;

         Next := Last + 1;
      end loop;

      Success := True;
   end Receive_Exact;

   --  Send_Socket may send only part of what it is given.
   procedure Send_All (S : Socket_Type; Data : Stream_Element_Array) is
      First : Stream_Element_Offset := Data'First;
      Last  : Stream_Element_Offset;
   begin
      while First <= Data'Last loop
         Send_Socket (S, Data (First .. Data'Last), Last);
         First := Last + 1;
      end loop;
   end Send_All;

   ----------
   -- Open --
   ----------

   procedure Open (Ready : out Boolean) is
   begin
      Create_Socket (Listener);
      Set_Socket_Option (Listener, Socket_Level, (Reuse_Address, True));
      --  This machine only: the proxy is not reachable from the network.
      Bind_Socket
        (Listener,
         (Family => Family_Inet,
          Addr   => Loopback_Inet_Addr,
          Port   => Port_Type (Settings.Listen_Port)));
      Listen_Socket (Listener);
      Journal.Note
        ("listening on port" & Settings.Listen_Port'Image
         & ", controller on port" & Settings.Controller_Port'Image);
      Ready := True;
   exception
      when Socket_Error =>
         Close (Listener);
         Ready := False;
   end Open;

   ---------------------
   -- Wait_For_Client --
   ---------------------

   procedure Wait_For_Client (Connected : out Boolean) is
      Peer : Sock_Addr_Type;
   begin
      Connected := False;
      Accept_Socket (Listener, Client, Peer);
      Create_Socket (Controller);
      Connect_Socket
        (Controller,
         (Family => Family_Inet,
          Addr   => Loopback_Inet_Addr,
          Port   => Port_Type (Settings.Controller_Port)));
      Connected := True;
   exception
      when Socket_Error =>
         Hang_Up;
   end Wait_For_Client;

   ------------------
   -- Read_Request --
   ------------------

   procedure Read_Request
     (Data   : out Chunk;
      Length : out Natural;
      Alive  : out Boolean)
   is
      Buffer : Stream_Element_Array
        (1 .. Warden.Modbus.Max_Message);
      Deadline : constant Time := Clock + Request_Timeout;
      Complete        : Boolean;
      Declared_Length : Natural;
      Frame_Length    : Natural;
   begin
      Data := (others => 0);
      Length := 0;
      Alive := False;

      --  First collect the complete seven-byte MBAP header.
      Receive_Exact (Client, Buffer (1 .. 7), Deadline, Complete);

      if not Complete then
         return;
      end if;

      --  MBAP Length counts the Unit ID and PDU, but not the first
      --  six bytes of the header. Legal complete frames are 8..260 bytes.
      Declared_Length :=
        Natural (Buffer (5)) * 256 + Natural (Buffer (6));

      if Declared_Length < 2
        or else Declared_Length > Warden.Modbus.Max_Message - 6
      then
         --  Give the gate the header so it rejects the incomplete frame.
         --  Do not wait for or allocate an attacker-claimed oversized body.
         Frame_Length := 7;
      else
         Frame_Length := Declared_Length + 6;

         --  Collect exactly this frame's remaining bytes. Any following
         --  frame stays in the socket for the next Read_Request call.
         Receive_Exact
           (Client,
            Buffer (8 .. Stream_Element_Offset (Frame_Length)),
            Deadline,
            Complete);

         if not Complete then
            return;
         end if;
      end if;

      for I in 1 .. Frame_Length loop
         Data (I - 1) := Byte (Buffer (Stream_Element_Offset (I)));
      end loop;

      Length := Frame_Length;
      Alive := True;
   exception
      when Socket_Error =>
         Length := 0;
         Alive := False;
   end Read_Request;

   -------------
   -- Forward --
   -------------

   procedure Forward
     (Request   : Gate.Approved;
      Delivered : out Boolean)
   is
      Message : constant Byte_Array := Gate.Bytes (Request);
      Output  : Stream_Element_Array (1 .. Message'Length);
      Answer  : Stream_Element_Array (1 .. Max_Read);
      Last    : Stream_Element_Offset;
   begin
      Delivered := False;

      for I in Message'Range loop
         Output (Stream_Element_Offset (I - Message'First) + 1) :=
           Stream_Element (Message (I));
      end loop;
      Send_All (Controller, Output);

      Receive_Socket (Controller, Answer, Last);

      if Last >= Answer'First then
         Send_All (Client, Answer (Answer'First .. Last));
         Delivered := True;
      end if;
   exception
      when Socket_Error =>
         Delivered := False;
   end Forward;

   -------------
   -- Hang_Up --
   -------------

   procedure Hang_Up is
   begin
      Close (Client);
      Close (Controller);
   end Hang_Up;

end Warden.Wire;
