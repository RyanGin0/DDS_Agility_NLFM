function receipt=commandReceipt(action,receipt,identity)
%COMMANDRECEIPT Positive PS receipt evidence, independent of waveform state.
% Caller supplies only CRC/transaction-checked STATUS or a fully checked ACK.
% NONE/IDENTITY_CHANGED means unconfirmed, never proof of non-delivery.
names={'build_id','boot_epoch','transaction_id','operation_id'};
if ~isstruct(identity) || ~isscalar(identity) || ~all(isfield(identity,names))
    error('Waveform:ReceiptIdentity','Complete command identity required.');
end
for k=1:4
    % A diagnostic STATUS may report no boot epoch/operation yet. It cannot
    % prove receipt of a mutation, whose begin identity is strictly nonzero.
    floorValue=1;if strcmp(action,'status') && k~=3,floorValue=0;end
    validateattributes(identity.(names{k}),{'numeric'}, ...
        {'scalar','real','finite','integer','>=',floorValue,'<=',4294967295});
end
switch action
    case 'begin'
        receipt=struct('received',false,'basis','NONE','outcome','UNKNOWN', ...
            'build_id',uint32(identity.build_id),'boot_epoch',uint32(identity.boot_epoch), ...
            'transaction_id',uint32(identity.transaction_id),'operation_id',uint32(identity.operation_id), ...
            'status_transaction_id',uint32(0));
    case 'status'
        if isempty(receipt),return,end
        if receipt.build_id~=identity.build_id || receipt.boot_epoch~=identity.boot_epoch
            receipt.received=false;receipt.basis='IDENTITY_CHANGED';receipt.outcome='UNKNOWN';
        elseif receipt.operation_id==identity.operation_id
            receipt.received=true;receipt.basis='PS_STATUS_OPERATION';
            receipt.status_transaction_id=uint32(identity.transaction_id);
        end
    case 'terminal'
        if isempty(receipt) || any(cellfun(@(n)receipt.(n)~=identity.(n),names))
            error('Waveform:ReceiptIdentity','Terminal ACK command identity mismatch.');
        end
        receipt.received=true;receipt.basis='TERMINAL_ACK';receipt.outcome='CONFIRMED';
    otherwise
        error('Waveform:ReceiptAction','Unsupported receipt action.');
end
end
